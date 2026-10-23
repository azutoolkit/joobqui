import { describe, expect, it } from 'vitest'
import { SimEngine, type SimWorkflow, type StepSpec } from '~/mock/sim-engine'
import { baseDetail, SCENARIOS } from '~/mock/scenarios'
import { Prng } from '~/utils/prng'

const spec = (over: Partial<StepSpec> & Pick<StepSpec, 'id'>): StepSpec => ({
  kind: 'activity', depends_on: [], activity: 'Do', duration_ms: [100, 100], max_attempts: 3, backoff_ms: 100, fails: 0, ...over,
})

function simulate(specs: StepSpec[], run: (engine: SimEngine, sim: SimWorkflow) => void, timeout_ms?: number) {
  const engine = new SimEngine(new Prng(1))
  const scenario = { name: 'test', build: () => specs, queries: [] }
  const sim: SimWorkflow = { base: baseDetail('wf-1', scenario, specs), specs, events: [], due: new Map(), timeout_ms }
  sim.events.push({ seq: 1, ts: 0, type: 'workflow_started', step_id: null, attempt: null, data: { input: null } })
  run(engine, sim)
  return { engine, sim }
}

/** Advances time in 100ms steps until nothing is left to do or `limit` ms pass. */
function runToEnd(engine: SimEngine, sim: SimWorkflow, limit = 60_000) {
  for (let t = 0; t <= limit; t += 100) engine.advance(sim, t)
}

describe('SimEngine', () => {
  it('runs a chain to completion in dependency order', () => {
    const { engine, sim } = simulate([spec({ id: 'a' }), spec({ id: 'b', depends_on: ['a'] })], (e, s) => runToEnd(e, s))
    const state = engine.state(sim)
    expect(state.status).toBe('completed')
    const order = sim.events.filter((e) => e.type === 'step_completed').map((e) => e.step_id)
    expect(order).toEqual(['a', 'b'])
  })

  it('retries a flaky step with backoff, then succeeds', () => {
    const { engine, sim } = simulate([spec({ id: 'a', fails: 2 })], (e, s) => runToEnd(e, s))
    expect(engine.state(sim).status).toBe('completed')
    expect(sim.events.filter((e) => e.type === 'step_retrying')).toHaveLength(2)
    expect(engine.state(sim).steps[0]?.attempt).toBe(3)
  })

  it('compensates completed steps newest first when a later step fails for good', () => {
    const specs = [
      spec({ id: 'a', compensate: 'UndoA' }),
      spec({ id: 'b', depends_on: ['a'], compensate: 'UndoB' }),
      spec({ id: 'c', depends_on: ['b'], fails: Infinity, fatal: true }),
    ]
    const { engine, sim } = simulate(specs, (e, s) => runToEnd(e, s))
    expect(engine.state(sim).status).toBe('failed')
    const undone = sim.events.filter((e) => e.type === 'step_completed' && e.step_id?.startsWith('compensate:')).map((e) => e.step_id)
    expect(undone).toEqual(['compensate:b', 'compensate:a'])
    expect(engine.state(sim).steps.filter((s) => s.compensated).map((s) => s.id).sort()).toEqual(['a', 'b'])
  })

  it('waits on a signal step until it is signalled', () => {
    const specs = [spec({ id: 'wait', kind: 'signal', signal: 'go', duration_ms: [0, 0] }), spec({ id: 'after', depends_on: ['wait'] })]
    const { engine, sim } = simulate(specs, (e, s) => runToEnd(e, s, 5000))
    expect(engine.state(sim).steps[0]?.status).toBe('waiting')
    expect(engine.nextDue(sim)).toBeNull()

    engine.external(sim, 6000, 'signal_received', null, { name: 'go', payload: 1 })
    engine.external(sim, 6000, 'step_completed', 'wait', { output: 1 })
    runToEnd(engine, sim, 20_000)
    expect(engine.state(sim).status).toBe('completed')
  })

  it('cancels with compensation', () => {
    const specs = [spec({ id: 'a', compensate: 'UndoA' }), spec({ id: 'b', depends_on: ['a'], duration_ms: [50_000, 50_000] })]
    const { engine, sim } = simulate(specs, (e, s) => {
      for (let t = 0; t <= 1000; t += 100) e.advance(s, t)
      e.external(s, 1100, 'workflow_cancel_requested')
      for (let t = 1200; t <= 10_000; t += 100) e.advance(s, t)
    })
    expect(engine.state(sim).status).toBe('cancelled')
    expect(sim.events.some((e) => e.step_id === 'compensate:a' && e.type === 'step_completed')).toBe(true)
  })

  it('times out a run that stays open too long: undoes finished steps, then ends timed_out', () => {
    const specs = [spec({ id: 'a', compensate: 'UndoA' }), spec({ id: 'b', depends_on: ['a'], duration_ms: [50_000, 50_000] })]
    let during: ReturnType<SimEngine['state']> | undefined
    const { engine, sim } = simulate(specs, (e, s) => {
      for (let t = 0; t < 2000; t += 100) e.advance(s, t)
      expect(e.state(s).cancel_requested).toBe(false) // still within its time
      for (let t = 2000; t <= 10_000; t += 100) {
        e.advance(s, t)
        if (!during && e.state(s).compensating) during = e.state(s)
      }
    }, 2000)

    const request = sim.events.find((e) => e.type === 'workflow_cancel_requested')!
    expect(request.data).toMatchObject({ trigger: 'timeout', reason: 'workflow timeout' })
    expect(request.ts).toBeGreaterThanOrEqual(2000)
    expect(during?.cancel_trigger).toBe('timeout')
    expect(sim.events.find((e) => e.type === 'compensation_started')?.data?.trigger).toBe('timeout')
    expect(sim.events.some((e) => e.step_id === 'compensate:a' && e.type === 'step_completed')).toBe(true)
    expect(engine.state(sim).status).toBe('timed_out')
    expect(sim.events.some((e) => e.type === 'workflow_failed' || e.type === 'workflow_cancelled')).toBe(false)
  })

  it('an operator cancel before the deadline ends cancelled, not timed out', () => {
    const { engine, sim } = simulate([spec({ id: 'a' }), spec({ id: 'b', depends_on: ['a'], duration_ms: [50_000, 50_000] })], (e, s) => {
      for (let t = 0; t < 1000; t += 100) e.advance(s, t)
      e.external(s, 1000, 'workflow_cancel_requested', null, { reason: 'stop' })
      for (let t = 1100; t <= 10_000; t += 100) e.advance(s, t)
    }, 5000)
    expect(engine.state(sim).status).toBe('cancelled')
    expect(sim.events.filter((e) => e.type === 'workflow_cancel_requested')).toHaveLength(1)
    expect(sim.events.some((e) => e.type === 'workflow_timed_out')).toBe(false)
  })

  it('a timeout with nothing to undo ends timed out at once', () => {
    const { engine, sim } = simulate([spec({ id: 'slow', duration_ms: [50_000, 50_000] })], (e, s) => {
      for (let t = 0; t <= 3000; t += 100) e.advance(s, t)
    }, 1500)
    expect(engine.state(sim).status).toBe('timed_out')
    expect(sim.events.some((e) => e.type === 'compensation_started')).toBe(false)
  })

  it('does not time out a run that finishes in time, and reports the deadline as the next thing due', () => {
    const { engine, sim } = simulate([spec({ id: 'a' })], (e, s) => {
      e.advance(s, 0)
      expect(e.nextDue(s)).not.toBeNull()
      runToEnd(e, s, 5000)
    }, 60_000)
    expect(engine.state(sim).status).toBe('completed')
    expect(sim.events.some((e) => e.type === 'workflow_cancel_requested')).toBe(false)

    const idle = simulate([spec({ id: 'w', kind: 'signal', signal: 'go' })], (e, s) => e.advance(s, 0), 5000)
    expect(idle.engine.nextDue(idle.sim)).toBe(5000) // nothing else is due: the deadline is
  })

  it('is deterministic for a seed', () => {
    const run = () => {
      const engine = new SimEngine(new Prng(5))
      const specs = SCENARIOS[0]!.build(new Prng(5))
      const sim: SimWorkflow = { base: baseDetail('x', SCENARIOS[0]!, specs), specs, events: [], due: new Map() }
      sim.events.push({ seq: 1, ts: 0, type: 'workflow_started', step_id: null, attempt: null, data: null })
      runToEnd(engine, sim, 30_000)
      return JSON.stringify(sim.events)
    }
    expect(run()).toBe(run())
  })
})
