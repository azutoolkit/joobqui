import { beforeEach, describe, expect, it, vi } from 'vitest'
import { createPinia, setActivePinia } from 'pinia'
import { createMockDriver } from '~/services/api/mockDriver'
import { getApi, setApi } from '~/services/api/registry'
import { useQueueStore } from '~/stores/useQueueStore'
import { useTelemetryStore } from '~/stores/useTelemetryStore'
import { useWorkerStore } from '~/stores/useWorkerStore'
import { useWorkflowStore } from '~/stores/useWorkflowStore'
import { EventBuffer } from '~/utils/event-buffer'
import type { RealtimeEvent } from '~/types/events'

const NOW = 1_800_000_000_000
const install = (failureRate = 0) => {
  const driver = createMockDriver({ latencyMs: [0, 0], failureRate, now: () => NOW })
  setApi(driver)
  return driver
}
const env = <T extends RealtimeEvent['type']>(type: T, data: Extract<RealtimeEvent, { type: T }>['data']) =>
  ({ v: 1, id: `${Math.random()}`, ts: NOW, type, data }) as unknown as RealtimeEvent

beforeEach(() => setActivePinia(createPinia()))

describe('queue store', () => {
  it('loads queues and pauses optimistically, before the server answers', async () => {
    install()
    const store = useQueueStore()
    await store.load()
    const name = store.queues[0]!.name

    const pending = store.setPaused(name, true)
    expect(store.byName(name)?.paused).toBe(true) // visible immediately
    await pending
    expect(store.byName(name)?.paused).toBe(true)
  })

  it('rolls a failed command back and rethrows', async () => {
    install(1)
    const store = useQueueStore()
    await store.load()
    const name = store.queues[0]!.name

    await expect(store.setPaused(name, true)).rejects.toMatchObject({ code: 'unavailable' })
    expect(store.byName(name)?.paused).toBe(false)
    await expect(store.setConcurrency(name, 99)).rejects.toBeDefined()
    expect(store.byName(name)?.concurrency).not.toBe(99)
  })

  it('pauses every queue, reporting the ones that failed', async () => {
    install()
    const store = useQueueStore()
    await store.load()
    expect(await store.setAllPaused(true)).toEqual([])
    expect(store.allPaused).toBe(true)
  })

  it('redrives selected rows, putting back the ones the server refused', async () => {
    install()
    const store = useQueueStore()
    await store.loadDlq()
    const total = store.dlq.length
    const good = store.dlq.find((e) => e.redrivable)!
    const stub = store.dlq.find((e) => !e.redrivable)!

    const outcome = await store.redrive([good.jid, stub.jid])

    expect(outcome.succeeded).toBe(1)
    expect(outcome.unredrivable).toEqual([stub.jid])
    expect(store.dlq.map((e) => e.jid)).toContain(stub.jid)
    expect(store.dlq.map((e) => e.jid)).not.toContain(good.jid)
    expect(store.dlq).toHaveLength(total - 1)
    expect(store.bulk).toBeNull()
  })

  it('restores rows whose bulk command failed', async () => {
    install(1)
    const store = useQueueStore()
    await store.loadDlq()
    const total = store.dlq.length
    const jids = store.dlq.slice(0, 3).map((e) => e.jid)

    await expect(store.purge(jids)).rejects.toBeDefined()

    expect(store.dlq).toHaveLength(total)
  })

  it('filters the DLQ by queue and selects rows', async () => {
    install()
    const store = useQueueStore()
    await store.loadDlq()
    const queue = store.dlq[0]!.queue
    await store.setDlqQueue(queue)
    expect(store.dlq.every((e) => e.queue === queue)).toBe(true)

    store.selectAll(true)
    expect(store.selected.size).toBe(store.dlq.length)
    store.toggle(store.dlq[0]!.jid)
    expect(store.selected.size).toBe(store.dlq.length - 1)
  })

  it('applies realtime queue events and flags a stale DLQ', async () => {
    install()
    const store = useQueueStore()
    await store.load()
    const name = store.queues[1]!.name
    store.applyEvent(env('queue.paused', { queue: name }))
    expect(store.byName(name)?.paused).toBe(true)
    store.applyEvent(env('queue.resized', { queue: name, concurrency: 33 }))
    expect(store.byName(name)?.concurrency).toBe(33)
    store.applyEvent(env('job.dead', { jid: 'x', queue: name }))
    expect(store.dlqStale).toBe(true)
  })
})

describe('workflow store', () => {
  it('lists with filters and opens a workflow with its history', async () => {
    install()
    const store = useWorkflowStore()
    store.filters.status = 'failed'
    await store.loadList()
    expect(store.items.length).toBeGreaterThan(0)
    expect(store.items.every((w) => w.status === 'failed')).toBe(true)

    await store.open(store.items[0]!.id)
    expect(store.view?.status).toBe('failed')
    expect(store.events[0]?.type).toBe('workflow_started')
    expect(store.view?.compensating).toBeDefined()
  })

  it('time-travels: the scrubber shows the workflow as it was', async () => {
    install()
    const store = useWorkflowStore()
    await store.loadList()
    const completed = store.items.find((w) => w.status === 'completed')!
    await store.open(completed.id)

    store.scrubSeq = 1
    expect(store.live).toBe(false)
    expect(store.view?.status).toBe('running')
    expect(store.view?.steps.every((s) => s.status === 'pending')).toBe(true)

    store.scrubSeq = null
    expect(store.view?.status).toBe('completed')
  })

  it('terminates optimistically and withdraws the change if the server refuses', async () => {
    const driver = install()
    const store = useWorkflowStore()
    await store.loadList()
    const running = store.items.find((w) => w.status === 'running')!
    await store.open(running.id)

    const pending = store.terminate(running.id, 'test')
    expect(store.view?.status).toBe('terminated')
    await pending

    // a refusal: swap in a failing driver
    const failing = createMockDriver({ latencyMs: [0, 0], failureRate: 1, now: () => NOW })
    failing.world.listWorkflows() // same seed, same workflows
    setApi(failing)
    const other = store.items.find((w) => w.status === 'running' && w.id !== running.id)!
    await store.open(other.id)
    await expect(store.terminate(other.id)).rejects.toBeDefined()
    expect(store.view?.status).toBe('running')
    void driver
  })

  it('appends streamed history in order and refetches on a gap', async () => {
    install()
    const store = useWorkflowStore()
    await store.loadList()
    const running = store.items.find((w) => w.status === 'running')!
    await store.open(running.id)
    const last = store.maxSeq

    store.applyEvent(env('history.appended', { workflow_id: running.id, event: { seq: last + 1, ts: NOW, type: 'signal_received', step_id: null, attempt: null, data: { name: 'x' } } }))
    expect(store.maxSeq).toBe(last + 1)

    store.applyEvent(env('history.appended', { workflow_id: running.id, event: { seq: last + 1, ts: NOW, type: 'signal_received', step_id: null, attempt: null, data: { name: 'x' } } }))
    expect(store.events.filter((e) => e.seq === last + 1)).toHaveLength(1) // duplicate ignored

    const fetch = vi.spyOn(await import('~/services/api/registry').then((m) => m.getApi().workflows), 'get')
    store.applyEvent(env('history.appended', { workflow_id: running.id, event: { seq: last + 9, ts: NOW, type: 'signal_received', step_id: null, attempt: null, data: null } }))
    expect(fetch).toHaveBeenCalled()
  })

  it('patches the list from workflow.updated and flags unknown workflows', async () => {
    install()
    const store = useWorkflowStore()
    await store.loadList()
    const w = store.items[0]!
    store.applyEvent(env('workflow.updated', { id: w.id, status: 'failed', seq: 999 }))
    expect(store.items[0]).toMatchObject({ status: 'failed', seq: 999 })

    store.applyEvent(env('workflow.updated', { id: w.id, status: 'running', seq: 998 })) // late, older
    expect(store.items[0]).toMatchObject({ status: 'failed', seq: 999 })

    store.applyEvent(env('workflow.updated', { id: 'brand-new', status: 'running', seq: 1 }))
    expect(store.listStale).toBe(true)
  })

  it('starts a workflow and marks the list stale', async () => {
    install()
    const store = useWorkflowStore()
    const started = await store.start({ name: 'user-onboarding' })
    expect(started.status).toBe('running')
    expect(store.listStale).toBe(true)
  })
})

describe('telemetry store', () => {
  it('loads a window and appends live ticks without exceeding it', async () => {
    install()
    const store = useTelemetryStore()
    await store.load('1m')
    const size = store.summary!.throughput.length

    const tick = (ts: number) => env('metrics.tick', { ts, kpis: { ...store.kpis, throughput_per_sec: 7 }, latency: { p50: 1, p95: 2, p99: 3 } })
    store.applyTick((tick(NOW + 5000) as Extract<RealtimeEvent, { type: 'metrics.tick' }>).data)
    expect(store.summary!.throughput).toHaveLength(size) // one in, oldest out
    expect(store.summary!.throughput.at(-1)).toEqual({ t: NOW + 5000, v: 7 })
    expect(store.kpis.throughput_per_sec).toBe(7)
  })
})

describe('worker store', () => {
  it('tracks heartbeats and marks silent nodes stale', async () => {
    install()
    const store = useWorkerStore()
    await store.load()
    expect(store.list).toHaveLength(5)
    const w = store.list[0]!
    store.heartbeat({ ...w, last_heartbeat: Date.now() - 60_000 })
    store.tickClock()
    expect(store.isStale(store.list.find((x) => x.id === w.id)!)).toBe(true)
    store.left(w.id)
    expect(store.list).toHaveLength(4)
  })
})

describe('EventBuffer', () => {
  it('delivers a burst as one batch', () => {
    vi.useFakeTimers()
    try {
      const batches: number[][] = []
      const buffer = new EventBuffer<number>((b) => batches.push(b), 100)
      ;[1, 2, 3].forEach((n) => buffer.push(n))
      expect(batches).toEqual([])
      vi.advanceTimersByTime(100)
      expect(batches).toEqual([[1, 2, 3]])
      buffer.push(4)
      buffer.drain()
      expect(batches).toEqual([[1, 2, 3], [4]])
    } finally {
      vi.useRealTimers()
    }
  })
})

describe('review regressions', () => {
  it('reports exactly the queues whose pause failed', async () => {
    install()
    const store = useQueueStore()
    await store.load()
    const [a, b, c] = store.queues.map((q) => q.name)
    const api = getApi()
    const pause = api.queues.pause.bind(api.queues)
    api.queues.pause = async (name: string) => (name === b ? Promise.reject(new Error('nope')) : pause(name))
    const failed = await store.setAllPaused(true)
    expect(failed).toEqual([b])
    expect(store.byName(b!)?.paused).toBe(false)
    expect(store.byName(a!)?.paused).toBe(true)
    expect(store.byName(c!)?.paused).toBe(true)
  })

  it('folds job events into queue counters', async () => {
    install()
    const store = useQueueStore()
    await store.load()
    const q = store.queues[0]!
    store.applyEvent(env('job.enqueued', { jid: 'j', queue: q.name }))
    expect(store.byName(q.name)?.size).toBe(q.size + 1)
    store.applyEvent(env('job.started', { jid: 'j', queue: q.name }))
    expect(store.byName(q.name)?.processing).toBe(q.processing + 1)
  })

  it('ignores a response that arrives after a newer request', async () => {
    const { createLatest } = await import('~/utils/latest')
    const begin = createLatest()
    const first = begin()
    const second = begin()
    expect(first()).toBe(false)
    expect(second()).toBe(true)
  })
})

describe('realtime router', () => {
  it('keeps applying a batch after one event fails', async () => {
    vi.useFakeTimers()
    const { connectRealtime } = await import('~/services/realtime')
    const handlers: ((e: RealtimeEvent) => void)[] = []
    const api = { stream: () => ({ status: 'open', start() {}, stop() {}, onEvent: (h: (e: RealtimeEvent) => void) => (handlers.push(h), () => {}), onStatus: () => () => {} }) } as never
    const applied: string[] = []
    const stores = {
      ui: { noteEvent() {}, connection: 'closed' },
      telemetry: { applyTick: () => { throw new Error('bad tick') } },
      workers: { heartbeat: (w: { id: string }) => applied.push(w.id), left() {} },
      queues: { applyEvent() {}, loaded: false }, workflows: { applyEvent() {} },
    } as never
    const quiet = vi.spyOn(console, 'error').mockImplementation(() => {})
    connectRealtime(api, stores, 10)
    handlers[0]!(env('metrics.tick', { ts: 1, kpis: {} as never, latency: { p50: 1, p95: 1, p99: 1 } }))
    handlers[0]!(env('worker.heartbeat', { id: 'w-ok' } as never))
    vi.advanceTimersByTime(20)
    expect(applied).toEqual(['w-ok'])
    quiet.mockRestore()
    vi.useRealTimers()
  })
})

describe('dead-letter operations and queue counters', () => {
  it('refreshes per-queue dead counts after a bulk re-drive, so the badge does not lag', async () => {
    install()
    const store = useQueueStore()
    await store.load()
    await store.loadDlq(true)
    const before = store.totals.dead
    const jids = store.dlq.filter((e) => e.redrivable).slice(0, 3).map((e) => e.jid)
    await store.redrive(jids)
    await vi.waitFor(() => expect(store.totals.dead).toBe(before - 3))
  })
})
