import { describe, expect, it } from 'vitest'
import { Prng } from '~/utils/prng'
import { diff } from '~/utils/diff'
import { withOptimistic } from '~/utils/optimistic'
import { deriveStateAt } from '~/utils/derive-state'
import { DEFAULT_GRAPH_DIRECTION, layoutDag, topologyKey, NODE_HEIGHT, NODE_WIDTH } from '~/utils/dag-layout'
import { formatBytes, formatDuration, formatRelative, shortId } from '~/utils/format'
import { formatThrottle, throttleProblem } from '~/utils/throttle'
import type { HistoryEvent, StepView, WorkflowDetail } from '~/types/workflow'

describe('Prng', () => {
  it('is deterministic per seed and differs across seeds', () => {
    const a = new Prng(7), b = new Prng(7), c = new Prng(8)
    const run = (p: Prng) => Array.from({ length: 5 }, () => p.next())
    expect(run(a)).toEqual(run(b))
    expect(run(new Prng(7))).not.toEqual(run(c))
  })

  it('stays inside its bounds and makes uuid-shaped ids', () => {
    const p = new Prng(1)
    for (let i = 0; i < 200; i++) {
      const n = p.int(3, 9)
      expect(n).toBeGreaterThanOrEqual(3)
      expect(n).toBeLessThanOrEqual(9)
    }
    expect(p.uuid()).toMatch(/^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/)
  })
})

describe('diff', () => {
  it('reports adds, removes and replaces with JSON-pointer paths', () => {
    const ops = diff({ a: 1, b: { c: 2 }, gone: true, list: [1, 2] }, { a: 2, b: { c: 2, d: 3 }, list: [1, 2, 3] })
    expect(ops).toEqual(
      expect.arrayContaining([
        { op: 'replace', path: '/a', old: 1, value: 2 },
        { op: 'add', path: '/b/d', value: 3 },
        { op: 'remove', path: '/gone', old: true },
        { op: 'add', path: '/list/2', value: 3 },
      ]),
    )
    expect(ops).toHaveLength(4)
  })

  it('is empty for equal values and escapes slashes in keys', () => {
    expect(diff({ x: [1, { y: 2 }] }, { x: [1, { y: 2 }] })).toEqual([])
    expect(diff({ 'a/b': 1 }, { 'a/b': 2 })[0]?.path).toBe('/a~1b')
  })
})

describe('withOptimistic', () => {
  it('keeps the change when the request succeeds', async () => {
    let value = 0
    await withOptimistic({ apply: () => (value = 1), commit: async () => 'ok', rollback: () => (value = 0) })
    expect(value).toBe(1)
  })

  it('rolls back and rethrows when the request fails', async () => {
    let value = 0
    await expect(
      withOptimistic({ apply: () => (value = 1), commit: async () => { throw new Error('nope') }, rollback: () => (value = 0) }),
    ).rejects.toThrow('nope')
    expect(value).toBe(0)
  })

  it('shows the change before the request completes', async () => {
    let value = 0
    let release!: () => void
    const pending = withOptimistic({ apply: () => (value = 1), commit: () => new Promise<void>((r) => (release = r)), rollback: () => {} })
    expect(value).toBe(1)
    release()
    await pending
  })
})

const step = (id: string, depends_on: string[] = []): StepView => ({
  id, kind: 'activity', status: 'pending', depends_on, attempt: 0, activity: 'Do', signal: null, child_id: null,
  input: null, output: null, error: null, started_at: null, closed_at: null, compensated: false, max_attempts: 3,
})

const base = (): WorkflowDetail => ({
  id: 'wf-1', name: 'order', status: 'running', started_at: 0, closed_at: null, def_hash: 'h', seq: 0, parent_id: null,
  steps_total: 3, steps_done: 0, input: null, output: null, failure: null, cancel_requested: false, cancel_trigger: 'cancel', compensating: false,
  compensation_incomplete: false, steps: [step('a'), step('b', ['a']), step('c', ['b'])], compensations: [], queries: [],
})

let seq = 0
const ev = (type: HistoryEvent['type'], step_id: string | null = null, data: Record<string, unknown> | null = null, attempt: number | null = null): HistoryEvent =>
  ({ seq: ++seq, ts: 1000 + seq, type, step_id, attempt, data })

describe('deriveStateAt', () => {
  seq = 0
  const history: HistoryEvent[] = [
    ev('workflow_started', null, { input: { n: 1 } }),
    ev('step_scheduled', 'a', { kind: 'activity', input: 1 }, 1),
    ev('step_started', 'a', null, 1),
    ev('step_completed', 'a', { output: 'A' }, 1),
    ev('step_scheduled', 'b', { kind: 'activity' }, 1),
    ev('step_started', 'b', null, 1),
    ev('step_failed', 'b', { type: 'Boom', message: 'bad', retryable: false }, 1),
    ev('compensation_started', null, { trigger: 'failure' }),
    ev('step_scheduled', 'compensate:a', { kind: 'compensation' }, 1),
    ev('step_started', 'compensate:a', null, 1),
    ev('step_completed', 'compensate:a', { output: 'undone' }, 1),
    ev('workflow_failed', null, { error: { type: 'Boom', message: 'bad', retryable: false } }),
  ]

  it('shows an empty run before anything happened', () => {
    const s = deriveStateAt(base(), history, 0)
    expect(s.status).toBe('pending')
    expect(s.steps.every((x) => x.status === 'pending')).toBe(true)
  })

  it('replays up to the chosen event', () => {
    const s = deriveStateAt(base(), history, 3)
    expect(s.status).toBe('running')
    expect(s.steps.find((x) => x.id === 'a')?.status).toBe('running')
    expect(s.seq).toBe(3)
  })

  it('tracks completion, failure, compensation and the final status', () => {
    const mid = deriveStateAt(base(), history, 7)
    expect(mid.steps.map((x) => x.status)).toEqual(['completed', 'failed', 'pending'])
    expect(mid.steps_done).toBe(1)

    expect(deriveStateAt(base(), history, 10).compensating).toBe(true) // while it is undoing steps

    const end = deriveStateAt(base(), history, 999)
    expect(end.status).toBe('failed')
    expect(end.compensating).toBe(false) // done: the run is closed
    expect(end.steps.find((x) => x.id === 'a')?.compensated).toBe(true)
    expect(end.failure?.type).toBe('Boom')
    expect(end.compensations.map((x) => x.id)).toEqual(['compensate:a'])
  })

  it('tells an operator cancel from a workflow timeout; the first request decides', () => {
    const run = (...requests: Record<string, unknown>[]) =>
      deriveStateAt(base(), requests.map((d) => ev('workflow_cancel_requested', null, d)), 999)
    expect(run({ reason: 'stop' }).cancel_trigger).toBe('cancel')
    expect(run({ trigger: 'timeout' }).cancel_trigger).toBe('timeout')
    expect(run({ trigger: 'timeout' }, { reason: 'stop' }).cancel_trigger).toBe('timeout')
    expect(run({ reason: 'stop' }, { trigger: 'timeout' }).cancel_trigger).toBe('cancel')
    expect(run({ trigger: 'timeout' }).cancel_requested).toBe(true)
  })

  it('does not mutate the base workflow', () => {
    const b = base()
    deriveStateAt(b, history, 999)
    expect(b.steps.every((x) => x.status === 'pending')).toBe(true)
  })
})

describe('layoutDag', () => {
  const steps = [{ id: 'a', depends_on: [] }, { id: 'b', depends_on: ['a'] }, { id: 'c', depends_on: ['a'] }, { id: 'd', depends_on: ['b', 'c'] }]

  it('lays dependencies out top to bottom when asked, without overlap', () => {
    const { nodes, edges } = layoutDag(steps, 'TB')
    const at = Object.fromEntries(nodes.map((n) => [n.id, n]))
    expect(at.a!.y + NODE_HEIGHT).toBeLessThan(at.b!.y)
    expect(at.b!.y + NODE_HEIGHT).toBeLessThan(at.d!.y)
    expect(at.b!.y).toBe(at.c!.y)
    expect(Math.abs(at.b!.x - at.c!.x)).toBeGreaterThanOrEqual(NODE_WIDTH)
    expect(edges.map((e) => e.id).sort()).toEqual(['a->b', 'a->c', 'b->d', 'c->d'])
  })

  it('lays them out left to right by default', () => {
    expect(DEFAULT_GRAPH_DIRECTION).toBe('LR')
    const { nodes } = layoutDag(steps)
    const at = Object.fromEntries(nodes.map((n) => [n.id, n]))
    expect(at.a!.x + NODE_WIDTH).toBeLessThan(at.b!.x)
    expect(at.b!.x + NODE_WIDTH).toBeLessThan(at.d!.x)
    expect(at.b!.y).not.toBe(at.c!.y)
  })

  it('keys topology only, not status', () => {
    expect(topologyKey(steps)).toBe(topologyKey(steps.map((s) => ({ ...s, status: 'running' }))))
    expect(topologyKey(steps)).not.toBe(topologyKey(steps.slice(0, 2)))
  })
})

describe('format', () => {
  it('formats durations, sizes and relative times', () => {
    expect(formatDuration(450)).toBe('450ms')
    expect(formatDuration(2500)).toBe('2.5s')
    expect(formatDuration(125_000)).toBe('2m 5s')
    expect(formatBytes(512)).toBe('512 KB')
    expect(formatBytes(2048)).toBe('2.0 MB')
    expect(formatRelative(1000, 4000)).toBe('just now')
    expect(formatRelative(0, 61_000)).toBe('1m 1s ago')
    expect(shortId('abcdefghijkl')).toBe('abcdefgh…')
  })
})

describe('throttle', () => {
  it('formats a throttle in the largest whole unit', () => {
    expect(formatThrottle({ limit: 10, period_ms: 60_000 })).toBe('10 / min')
    expect(formatThrottle({ limit: 20, period_ms: 1_000 })).toBe('20 / s')
    expect(formatThrottle({ limit: 500, period_ms: 3_600_000 })).toBe('500 / h')
    expect(formatThrottle({ limit: 1, period_ms: 86_400_000 })).toBe('1 / day')
    expect(formatThrottle({ limit: 100, period_ms: 300_000 })).toBe('100 / 5 min')
    expect(formatThrottle({ limit: 3, period_ms: 1_500 })).toBe('3 / 1500 ms')
  })

  it('names the problem the server would refuse', () => {
    expect(throttleProblem(1, 1_000)).toBeNull()
    expect(throttleProblem(100_000, 86_400_000)).toBeNull()
    expect(throttleProblem(0, 1_000)).toMatch(/limit/)
    expect(throttleProblem(Number.NaN, 1_000)).toMatch(/limit/)
    expect(throttleProblem(10, 999)).toMatch(/period/)
    expect(throttleProblem(10, 86_400_001)).toMatch(/period/)
  })
})
