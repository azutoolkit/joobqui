import { describe, expect, it, vi } from 'vitest'
import { MockWorld } from '~/mock/world'
import { createMockDriver } from '~/services/api/mockDriver'
import { MockTransport } from '~/mock/transport'
import { toApiError } from '~/services/api/http'
import { ApiError } from '~/types/api'
import { isRealtimeEvent, type RealtimeEvent } from '~/types/events'
import { queueLatencyAt, summary } from '~/mock/telemetry'
import { RANGES, WINDOWS } from '~/types/telemetry'

const NOW = 1_800_000_000_000
const world = () => new MockWorld(42, NOW)

describe('MockWorld seed data', () => {
  it('is deterministic for a seed', () => {
    const a = world().listWorkflows({ limit: 200 }).items.map((w) => [w.id, w.status, w.seq])
    const b = world().listWorkflows({ limit: 200 }).items.map((w) => [w.id, w.status, w.seq])
    expect(a).toEqual(b)
    expect(a.length).toBeGreaterThan(30)
  })

  it('contains a realistic mix of workflow outcomes', () => {
    const statuses = new Set(world().listWorkflows({ limit: 200 }).items.map((w) => w.status))
    expect(statuses).toContain('completed')
    expect(statuses).toContain('running')
    expect([...statuses].some((s) => s === 'failed')).toBe(true)
  })

  it('has histories that start at seq 1 with no gaps', () => {
    const w = world()
    for (const summary of w.listWorkflows({ limit: 200 }).items) {
      const seqs = w.history(summary.id).map((e) => e.seq)
      expect(seqs).toEqual(seqs.map((_, i) => i + 1))
      expect(w.history(summary.id)[0]?.type).toBe('workflow_started')
    }
  })

  it('has queues, workers and a dead-letter queue with unredrivable stubs', () => {
    const w = world()
    expect(w.listQueues().length).toBe(6)
    expect(w.listWorkers().length).toBe(5)
    const dlq = w.listDlq({ limit: 100 })
    expect(dlq.items.length).toBe(37)
    expect(dlq.items.some((e) => !e.redrivable)).toBe(true)
  })

  it('paginates with cursors', () => {
    const w = world()
    const first = w.listWorkflows({ limit: 10 })
    const second = w.listWorkflows({ limit: 10, cursor: first.next_cursor! })
    expect(first.items).toHaveLength(10)
    expect(second.items[0]?.id).not.toBe(first.items[0]?.id)
    expect(w.listWorkflows({ status: 'running', limit: 200 }).items.every((x) => x.status === 'running')).toBe(true)
  })
})

describe('MockWorld commands', () => {
  it('starts a workflow, then advances it with time', () => {
    const w = world()
    const started = w.startWorkflow({ name: 'report-generation' }, NOW)
    expect(w.getWorkflow(started.id).status).toBe('running')
    for (let t = NOW; t < NOW + 60_000; t += 500) w.tick(t)
    expect(['completed', 'failed']).toContain(w.getWorkflow(started.id).status)
  })

  it('rejects unknown workflows and conflicting commands with typed errors', () => {
    const w = world()
    expect(() => w.startWorkflow({ name: 'nope' }, NOW)).toThrow(ApiError)
    const done = w.listWorkflows({ status: 'completed' }).items[0]!
    expect(() => w.terminate(done.id, 'x', NOW)).toThrowError(/already completed/)
    expect(() => w.getWorkflow('missing')).toThrow(ApiError)
  })

  it('completes a waiting signal step when signalled', () => {
    const w = world()
    // order-fulfilment is the only scenario with a signal step
    let id: string | undefined
    for (let i = 0; i < 30 && !id; i++) {
      const s = w.startWorkflow({ name: 'order-fulfilment' }, NOW + i)
      for (let t = NOW; t < NOW + 90_000; t += 500) w.tick(t)
      const detail = w.getWorkflow(s.id)
      if (detail.steps.some((x) => x.status === 'waiting')) id = s.id
    }
    expect(id).toBeDefined()
    w.signal(id!, 'approve', { by: 'ops' }, NOW + 100_000)
    expect(w.getWorkflow(id!).steps.find((x) => x.id === 'manager_approval')?.status).toBe('completed')
  })

  it('terminates and cancels', () => {
    const w = world()
    const running = w.listWorkflows({ status: 'running' }).items
    w.terminate(running[0]!.id, 'enough', NOW)
    expect(w.getWorkflow(running[0]!.id).status).toBe('terminated')
    w.cancel(running[1]!.id, undefined, NOW)
    for (let t = NOW; t < NOW + 30_000; t += 500) w.tick(t)
    expect(['cancelled', 'completed', 'failed']).toContain(w.getWorkflow(running[1]!.id).status)
  })

  it('pauses queues, validates concurrency, and redrives or purges the DLQ', () => {
    const w = world()
    w.setPaused('default', true, NOW)
    expect(w.listQueues().find((q) => q.name === 'default')?.paused).toBe(true)
    expect(() => w.setConcurrency('default', 0, NOW)).toThrow(ApiError)
    w.setConcurrency('default', 20, NOW)
    expect(w.listQueues().find((q) => q.name === 'default')?.concurrency).toBe(20)

    const [good, stub] = [w.listDlq({ limit: 100 }).items.find((e) => e.redrivable)!, w.listDlq({ limit: 100 }).items.find((e) => !e.redrivable)!]
    const outcome = w.redrive([good.jid, stub.jid, 'nope'], NOW)
    expect(outcome).toEqual({ succeeded: 1, missing: ['nope'], unredrivable: [stub.jid], conflicted: [] })
    expect(w.purge({ queue: stub.queue, all: true }).succeeded).toBeGreaterThan(0)
  })
})

describe('MockWorld queue throttles', () => {
  const throttleOf = (w: MockWorld, name: string) => w.listQueues().find((q) => q.name === name)?.throttle

  it('seeds configured and console throttles', () => {
    const w = world()
    expect(throttleOf(w, 'mailers')).toEqual({ limit: 100, period_ms: 60_000, source: 'config' })
    expect(throttleOf(w, 'webhooks')?.source).toBe('config')
    expect(throttleOf(w, 'imports')).toEqual({ limit: 500, period_ms: 3_600_000, source: 'console' })
    expect(throttleOf(w, 'default')).toBeNull()
  })

  it('sets and clears a console throttle, emitting the events the server emits', () => {
    const w = world()
    const seen: RealtimeEvent[] = []
    w.onEvent((e) => seen.push(e))
    w.setThrottle('default', 100_000, 86_400_000, NOW)
    expect(throttleOf(w, 'default')).toEqual({ limit: 100_000, period_ms: 86_400_000, source: 'console' })
    w.setThrottle('default', 1, 1_000, NOW)
    expect(throttleOf(w, 'default')).toEqual({ limit: 1, period_ms: 1_000, source: 'console' })
    w.clearThrottle('default', NOW)
    expect(throttleOf(w, 'default')).toBeNull()
    w.clearThrottle('default', NOW) // removing none is fine, as on the server
    const throttleEvents = seen.filter((e) => e.type.startsWith('queue.'))
    expect(throttleEvents.map((e) => e.type)).toEqual(['queue.throttled', 'queue.throttled', 'queue.unthrottled', 'queue.unthrottled'])
    expect(throttleEvents.every(isRealtimeEvent)).toBe(true)
  })

  it('validates like the server: 404, then 422 for values out of range, then 409 for a configured throttle', () => {
    const w = world()
    const status = (fn: () => void) => {
      try {
        fn()
      } catch (e) {
        return e instanceof ApiError ? [e.status, e.code] : e
      }
      return 'no error'
    }
    expect(status(() => w.setThrottle('nope', 10, 1_000, NOW))).toEqual([404, 'not_found'])
    expect(status(() => w.clearThrottle('nope', NOW))).toEqual([404, 'not_found'])
    for (const [limit, ms] of [[0, 1_000], [100_001, 1_000], [1.5, 1_000], [10, 999], [10, 86_400_001], [10, 1_000.5]] as const) {
      expect(status(() => w.setThrottle('default', limit, ms, NOW))).toEqual([422, 'invalid_request'])
    }
    expect(status(() => w.setThrottle('mailers', 0, 1_000, NOW))).toEqual([422, 'invalid_request'])
    expect(status(() => w.setThrottle('mailers', 10, 1_000, NOW))).toEqual([409, 'conflict'])
    expect(status(() => w.clearThrottle('webhooks', NOW))).toEqual([409, 'conflict'])
    expect(throttleOf(w, 'mailers')?.source).toBe('config')
    expect(throttleOf(w, 'default')).toBeNull()
  })
})

describe('MockWorld realtime events', () => {
  it('emits valid envelopes for history, workflow and metrics events', () => {
    const w = world()
    const seen: RealtimeEvent[] = []
    w.onEvent((e) => seen.push(e))
    w.startWorkflow({ name: 'etl-pipeline' }, NOW)
    for (let t = NOW; t < NOW + 20_000; t += 500) w.tick(t)
    const types = new Set(seen.map((e) => e.type))
    expect(types).toContain('history.appended')
    expect(types).toContain('workflow.updated')
    expect(types).toContain('metrics.tick')
    expect(types).toContain('worker.heartbeat')
    expect(seen.every(isRealtimeEvent)).toBe(true)
    expect(new Set(seen.map((e) => e.id)).size).toBe(seen.length)
  })
})

describe('mock driver', () => {
  const driver = () => createMockDriver({ latencyMs: [0, 0], failureRate: 0, now: () => NOW })

  it('implements the contract with the capabilities all on', async () => {
    const d = driver()
    expect((await d.capabilities()).features.workflows).toBe(true)
    expect((await d.queues.list()).length).toBe(6)
    expect((await d.telemetry.summary('15m')).throughput).toHaveLength(WINDOWS['15m'].points)
  })

  it('fails commands (not reads) when failure injection is on', async () => {
    const flaky = createMockDriver({ latencyMs: [0, 0], failureRate: 1, now: () => NOW })
    await expect(flaky.queues.pause('default')).rejects.toMatchObject({ code: 'unavailable' })
    await expect(flaky.queues.list()).resolves.toHaveLength(6)
  })

  it('streams events from the world while started', async () => {
    vi.useFakeTimers()
    try {
      const d = driver()
      const transport = d.stream() as MockTransport
      const received: RealtimeEvent[] = []
      transport.onEvent((e) => received.push(e))
      transport.start()
      expect(transport.status).toBe('open')
      d.world.startWorkflow({ name: 'user-onboarding' }, Date.now())
      vi.advanceTimersByTime(3000)
      expect(received.length).toBeGreaterThan(0)
      transport.stop()
      expect(transport.status).toBe('closed')
    } finally {
      vi.useRealTimers()
    }
  })
})

describe('telemetry', () => {
  it('returns every window with the right shape and stable values', () => {
    const kpis = world().kpis(NOW)
    for (const range of RANGES) {
      const s = summary(range, NOW, kpis)
      expect(s.throughput).toHaveLength(WINDOWS[range].points)
      expect(s.latency.p99.every((p, i) => p.v >= s.latency.p50[i]!.v)).toBe(true)
    }
    expect(summary('1h', NOW, kpis).throughput).toEqual(summary('1h', NOW, kpis).throughput)
  })

  it('the live tick carries each queue\'s latency, from the same curve as the series for that queue', () => {
    const w = world()
    const names = w.listQueues().map((q) => q.name)
    const ticks: Extract<RealtimeEvent, { type: 'metrics.tick' }>['data'][] = []
    w.onEvent((e) => { if (e.type === 'metrics.tick') ticks.push(e.data) })
    w.tick(NOW + 60_000)
    const tick = ticks.at(-1)!
    expect(Object.keys(tick.latency_by_queue!).sort()).toEqual([...names].sort())
    for (const q of names) {
      const { p50, p95, p99 } = tick.latency_by_queue![q]!
      expect(p99).toBe(Math.round(queueLatencyAt(q, NOW + 60_000, 99)))
      expect(p50).toBeGreaterThan(0)
      expect(p95).toBeGreaterThanOrEqual(p50)
      expect(p99).toBeGreaterThanOrEqual(p95)
    }
    expect(new Set(names.map((q) => tick.latency_by_queue![q]!.p99)).size).toBeGreaterThan(1) // queues differ from each other
  })
})

describe('toApiError', () => {
  it('prefers the server error body, then falls back by status', () => {
    expect(toApiError({ status: 409, data: { error: { code: 'conflict', message: 'closed' } } })).toMatchObject({ code: 'conflict', status: 409 })
    expect(toApiError({ status: 401 }).unauthenticated).toBe(true)
    expect(toApiError({}).code).toBe('network')
    expect(toApiError({ status: 500, message: 'boom' }).code).toBe('http_error')
  })
})

describe('workflow re-drive', () => {
  it('starts a new run with the same name and input, only for unsuccessful runs', () => {
    const w = world()
    const failed = w.listWorkflows({ status: 'failed' }).items[0]!
    const detail = w.getWorkflow(failed.id)
    const next = w.redriveWorkflow(failed.id, NOW + 500)
    expect(next.id).not.toBe(failed.id)
    expect(next.name).toBe(failed.name)
    expect(w.getWorkflow(next.id).input).toEqual(detail.input)
    const done = w.listWorkflows({ status: 'completed' }).items[0]!
    expect(() => w.redriveWorkflow(done.id, NOW + 500)).toThrow(/only failed/)
  })
})
