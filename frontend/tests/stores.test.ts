import { beforeEach, describe, expect, it, vi } from 'vitest'
import { createPinia, setActivePinia } from 'pinia'
import { createMockDriver } from '~/services/api/mockDriver'
import { SCENARIOS } from '~/mock/scenarios'
import type { WorkflowDefinitionPage } from '~/types/workflow'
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
  it('sets, changes and removes a console throttle optimistically', async () => {
    install()
    const store = useQueueStore()
    await store.load()
    expect(store.byName('default')?.throttle).toBeNull()

    const pending = store.setThrottle('default', 10, 60_000)
    expect(store.byName('default')?.throttle).toEqual({ limit: 10, period_ms: 60_000, source: 'console' }) // visible immediately
    await pending
    await store.setThrottle('default', 5, 1_000)
    expect(store.byName('default')?.throttle).toEqual({ limit: 5, period_ms: 1_000, source: 'console' })

    const clearing = store.clearThrottle('default')
    expect(store.byName('default')?.throttle).toBeNull()
    await clearing
    await store.load()
    expect(store.byName('default')?.throttle).toBeNull()
  })

  it('rolls a refused throttle back: a configured one (409), bad values (422), a failed request', async () => {
    install()
    const store = useQueueStore()
    await store.load()
    const configured = store.byName('mailers')!.throttle
    expect(configured?.source).toBe('config')
    await expect(store.setThrottle('mailers', 1, 1_000)).rejects.toMatchObject({ status: 409 })
    expect(store.byName('mailers')?.throttle).toEqual(configured)
    await expect(store.clearThrottle('mailers')).rejects.toMatchObject({ status: 409 })
    expect(store.byName('mailers')?.throttle).toEqual(configured)

    const consoleThrottle = store.byName('imports')!.throttle
    expect(consoleThrottle?.source).toBe('console')
    await expect(store.setThrottle('imports', 0, 1_000)).rejects.toMatchObject({ status: 422 })
    expect(store.byName('imports')?.throttle).toEqual(consoleThrottle)

    install(1)
    setActivePinia(createPinia())
    const failing = useQueueStore()
    await failing.load()
    await expect(failing.clearThrottle('imports')).rejects.toMatchObject({ code: 'unavailable' })
    expect(failing.byName('imports')?.throttle).toEqual(consoleThrottle)
  })

  it('refuses throttle changes from a viewer (403) and keeps what was there', async () => {
    setApi(createMockDriver({ latencyMs: [0, 0], failureRate: 0, now: () => NOW, role: 'viewer' }))
    const store = useQueueStore()
    await store.load()
    await expect(store.setThrottle('default', 10, 60_000)).rejects.toMatchObject({ status: 403, code: 'forbidden_role' })
    expect(store.byName('default')?.throttle).toBeNull()
  })

  it('applies realtime throttle events, never dropping a configured throttle', async () => {
    install()
    const store = useQueueStore()
    await store.load()
    store.applyEvent(env('queue.throttled', { queue: 'default', limit: 7, period_ms: 2_000 }))
    expect(store.byName('default')?.throttle).toEqual({ limit: 7, period_ms: 2_000, source: 'console' })
    store.applyEvent(env('queue.unthrottled', { queue: 'default' }))
    expect(store.byName('default')?.throttle).toBeNull()
    store.applyEvent(env('queue.unthrottled', { queue: 'mailers' }))
    expect(store.byName('mailers')?.throttle?.source).toBe('config')
  })
})

describe('workflow store', () => {
  describe('registered workflows', () => {
    const withNames = (extra = 0) => setApi(createMockDriver({ latencyMs: [0, 0], failureRate: 0, now: () => NOW, definitions: extra }))
    const workflowsApi = async () => (await import('~/services/api/registry')).getApi().workflows

    it('lists the names without any run existing for them, sorted', async () => {
      withNames()
      const store = useWorkflowStore()
      expect(store.definitionsLoaded).toBe(false)
      await store.loadDefinitions()
      const names = store.definitions.map((d) => d.name)
      expect(store.definitionsLoaded).toBe(true)
      expect(names).toEqual([...names].sort())
      expect(names).toEqual(expect.arrayContaining(['order-fulfilment', 'ledger-close', 'user-onboarding']))
    })

    it('reads thousands of names a page at a time, and adds the next page to the ones shown', async () => {
      withNames(1500)
      const store = useWorkflowStore()
      await store.loadDefinitions()
      const total = SCENARIOS.length + 1500
      expect(store.definitions).toHaveLength(50)
      expect(store.definitionsTotal).toBe(total)
      expect(store.definitionsCursor).not.toBeNull()

      await store.loadDefinitions(false)
      expect(store.definitions).toHaveLength(100)
      const names = store.definitions.map((d) => d.name)
      expect(new Set(names).size).toBe(100)
      expect(names).toEqual([...names].sort())
    })

    it('stops at the last page, and ignores a request for more when there is no more', async () => {
      withNames(60)
      const store = useWorkflowStore()
      await store.loadDefinitions()
      await store.loadDefinitions(false)
      expect(store.definitions).toHaveLength(SCENARIOS.length + 60)
      expect(store.definitionsCursor).toBeNull()
      const spy = vi.spyOn(await workflowsApi(), 'definitions')
      await store.loadDefinitions(false)
      expect(spy).not.toHaveBeenCalled()
    })

    it('narrows to the names that match a search, in any case, and starts again from the first page', async () => {
      withNames(1500)
      const store = useWorkflowStore()
      await store.loadDefinitions()
      await store.loadDefinitions(false)

      store.definitionsQuery = '  ORDER-FUL '
      await store.loadDefinitions()
      expect(store.definitions.map((d) => d.name)).toEqual(['order-fulfilment'])
      expect(store.definitionsTotal).toBe(1)
      expect(store.definitionsCursor).toBeNull()

      store.definitionsQuery = 'invoice-run-'
      await store.loadDefinitions()
      expect(store.definitionsTotal).toBe(250)
      expect(store.definitions).toHaveLength(50)
    })

    it('keeps the names it already has when a refresh fails, and says so', async () => {
      withNames()
      const store = useWorkflowStore()
      await store.loadDefinitions()
      const before = store.definitions.length
      vi.spyOn(await workflowsApi(), 'definitions').mockRejectedValueOnce(new Error('down'))
      await store.loadDefinitions()
      expect(store.definitionsFailed).toBe(true)
      expect(store.definitions).toHaveLength(before)
      await store.loadDefinitions()
      expect(store.definitionsFailed).toBe(false)
    })

    it('drops an answer to a search that has since been replaced by another', async () => {
      withNames()
      const store = useWorkflowStore()
      let release!: (page: WorkflowDefinitionPage) => void
      vi.spyOn(await workflowsApi(), 'definitions').mockReturnValueOnce(new Promise((resolve) => (release = resolve)))

      store.definitionsQuery = 'zzz'
      const slow = store.loadDefinitions()
      store.definitionsQuery = 'order'
      await store.loadDefinitions()
      release({ items: [{ name: 'zzz-late' }], next_cursor: null, total: 1, truncated: false })
      await slow

      expect(store.definitions.map((d) => d.name)).toEqual(['order-fulfilment'])
    })

    it('suggests a few names for the dialog without touching the list, and only for the latest text', async () => {
      withNames(300)
      const store = useWorkflowStore()
      await store.loadDefinitions()
      const shown = store.definitions.length

      const stale = store.suggestDefinitions('o')
      const latest = store.suggestDefinitions('kyc-review-00', 5)
      expect(await stale).toBeNull()
      const page = await latest
      expect(page?.items).toHaveLength(5)
      expect(page?.total).toBe(17) // kyc-review-0003, -0009, ... -0099
      expect(store.definitions).toHaveLength(shown)
    })

    it('shows the search an answer belongs to, not what is typed, and keeps the overall count', async () => {
      withNames(300)
      const store = useWorkflowStore()
      await store.loadDefinitions()
      const overall = store.definitionsTotal
      expect(store.definitionsOverall).toBe(overall)

      store.definitionsQuery = 'kyc'
      expect(store.definitionsApplied).toBe('') // typed, not answered yet
      await store.loadDefinitions()
      expect(store.definitionsApplied).toBe('kyc')
      expect(store.definitionsTotal).toBeLessThan(overall)
      expect(store.definitionsOverall).toBe(overall) // the tab's count does not follow the search
    })

    it('continues the search that was answered when more is asked for, whatever has been typed since', async () => {
      withNames(600)
      const store = useWorkflowStore()
      store.definitionsQuery = 'invoice-run'
      await store.loadDefinitions()
      expect(store.definitions).toHaveLength(50)
      expect(store.definitionsTotal).toBe(100)

      store.definitionsQuery = 'zzz'
      await store.loadDefinitions(false)
      expect(store.definitions).toHaveLength(100)
      expect(store.definitions.every((d) => d.name.startsWith('invoice-run-'))).toBe(true)
      expect(store.definitionsApplied).toBe('invoice-run')
    })

    it('does not show a name twice when a page overlaps the one before it', async () => {
      withNames()
      const store = useWorkflowStore()
      vi.spyOn(await workflowsApi(), 'definitions')
        .mockResolvedValueOnce({ items: [{ name: 'a' }, { name: 'b' }], next_cursor: '2', total: 4, truncated: false })
        .mockResolvedValueOnce({ items: [{ name: 'b' }, { name: 'c' }], next_cursor: null, total: 4, truncated: false })
      await store.loadDefinitions()
      await store.loadDefinitions(false)
      expect(store.definitions.map((d) => d.name)).toEqual(['a', 'b', 'c'])
    })
  })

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

    // A refusal from the environment to which this store is bound.
    const failing = createMockDriver({ latencyMs: [0, 0], failureRate: 1, now: () => NOW })
    failing.world.listWorkflows() // same seed, same workflows
    driver.workflows.terminate = failing.workflows.terminate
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

  describe('events announced without their big payloads', () => {
    const open = async () => {
      install()
      const store = useWorkflowStore()
      await store.loadList()
      const running = store.items.find((w) => w.status === 'running')!
      await store.open(running.id)
      return { store, running, next: store.maxSeq + 1 }
    }
    const trimmedEvent = (seq: number) => ({ seq, ts: NOW, type: 'step_completed', step_id: 'a', attempt: 1, data: { output: { $truncated: 90000 }, truncated: ['output'] } }) as const
    const wholeEvent = (seq: number) => ({ ...trimmedEvent(seq), data: { output: { blob: 'x'.repeat(90000) } } })

    const registry = async () => (await import('~/services/api/registry')).getApi().workflows
    const announce = (store: ReturnType<typeof useWorkflowStore>, id: string, seq: number) =>
      store.applyEvent(env('history.appended', { workflow_id: id, event: trimmedEvent(seq) as never }))
    const marker = (store: ReturnType<typeof useWorkflowStore>, seq: number) => store.events.find((e) => e.seq === seq)?.data?.truncated

    it('fetches the whole event and swaps it in', async () => {
      const { store, running, next } = await open()
      const history = vi.spyOn(await registry(), 'history').mockResolvedValue([wholeEvent(next)] as never)

      announce(store, running.id, next)
      expect(marker(store, next)).toEqual(['output']) // shown at once, trimmed
      await vi.waitFor(() => expect(marker(store, next)).toBeUndefined())

      expect(history).toHaveBeenCalledWith(running.id, next - 1, 1)
      expect(JSON.stringify(store.events.find((e) => e.seq === next)?.data).length).toBeGreaterThan(90000)
    })

    it('tries again after a failure, and keeps the marker once it has given up', async () => {
      const { store, running, next } = await open() // before the clock stops: the mock backend answers on timers
      vi.useFakeTimers()
      try {
        const history = vi.spyOn(await registry(), 'history').mockRejectedValueOnce(new Error('offline')).mockResolvedValue([wholeEvent(next)] as never)
        announce(store, running.id, next)
        await vi.advanceTimersByTimeAsync(0)
        expect(marker(store, next)).toEqual(['output'])

        await vi.advanceTimersByTimeAsync(1000)
        expect(history).toHaveBeenCalledTimes(2)
        expect(marker(store, next)).toBeUndefined()

        history.mockReset().mockRejectedValue(new Error('offline'))
        const warn = vi.spyOn(console, 'warn').mockImplementation(() => {})
        announce(store, running.id, next + 1)
        await vi.advanceTimersByTimeAsync(10_000)
        expect(history).toHaveBeenCalledTimes(3) // the first try and two retries
        expect(marker(store, next + 1)).toEqual(['output'])
        expect(warn).toHaveBeenCalled()
      } finally {
        vi.useRealTimers()
      }
    })

    it('leaves another workflow alone when the answer arrives after switching to it', async () => {
      const { store, running, next } = await open()
      let answer!: (events: unknown[]) => void
      const api = await registry()
      const original = api.history.bind(api)
      vi.spyOn(api, 'history').mockImplementation(((id: string, after: number, limit: number) =>
        limit === 1 && after === next - 1 ? new Promise((resolve) => (answer = resolve)) : original(id, after, limit)) as never)
      announce(store, running.id, next)
      // another workflow, which happens to hold a trimmed event at the same position
      let other = ''
      for (const w of store.items.filter((w) => w.id !== running.id)) {
        if ((await original(w.id, next - 1, 1)).length === 1) (other = w.id)
        if (other) break
      }
      expect(other).not.toBe('')
      await store.open(other)
      store.events = store.events.map((e) => (e.seq === next ? (trimmedEvent(next) as never) : e))
      const before = JSON.stringify(store.events)

      answer([wholeEvent(next)])
      await new Promise((resolve) => setTimeout(resolve, 0))

      expect(JSON.stringify(store.events)).toBe(before)
    })

    it('ignores an answer that is not the event asked for', async () => {
      const { store, running, next } = await open()
      const api = await registry()
      vi.spyOn(api, 'history').mockImplementation(((_id: string, after: number) =>
        after === next - 1 ? Promise.resolve([wholeEvent(next + 1)]) : new Promise(() => {})) as never) // the second never answers
      announce(store, running.id, next)
      announce(store, running.id, next + 1)
      await new Promise((resolve) => setTimeout(resolve, 0))

      expect(marker(store, next)).toEqual(['output'])
      expect(marker(store, next + 1)).toEqual(['output']) // a wrong answer must not stand in for it
    })

    it('does not overwrite an event that was loaded whole in the meantime', async () => {
      const { store, running, next } = await open()
      let answer!: (events: unknown[]) => void
      vi.spyOn(await registry(), 'history').mockReturnValue(new Promise((resolve) => (answer = resolve)) as never)
      announce(store, running.id, next)
      store.events = store.events.map((e) => (e.seq === next ? ({ ...trimmedEvent(next), data: { output: 'from the reload' } } as never) : e))

      answer([wholeEvent(next)])
      await new Promise((resolve) => setTimeout(resolve, 0))

      expect(store.events.find((e) => e.seq === next)?.data?.output).toBe('from the reload')
    })

    it('swaps two events whose answers arrive in the other order', async () => {
      const { store, running, next } = await open()
      const answers = new Map<number, (events: unknown[]) => void>()
      vi.spyOn(await registry(), 'history').mockImplementation(((_id: string, after: number) => new Promise((resolve) => answers.set(after + 1, resolve))) as never)

      announce(store, running.id, next)
      announce(store, running.id, next + 1)
      answers.get(next + 1)!([wholeEvent(next + 1)])
      await vi.waitFor(() => expect(marker(store, next + 1)).toBeUndefined())
      expect(marker(store, next)).toEqual(['output']) // the other one is still waiting
      answers.get(next)!([wholeEvent(next)])
      await vi.waitFor(() => expect(marker(store, next)).toBeUndefined())
    })

    it('adds the whole event when a reload raced the announcement and dropped it', async () => {
      const { store, running, next } = await open()
      let answer!: (events: unknown[]) => void
      vi.spyOn(await registry(), 'history').mockReturnValue(new Promise((resolve) => (answer = resolve)) as never)
      announce(store, running.id, next)
      store.events = store.events.filter((e) => e.seq !== next) // a silent reload that read the history just before

      answer([wholeEvent(next)])
      await vi.waitFor(() => expect(store.events.some((e) => e.seq === next)).toBe(true))

      expect(marker(store, next)).toBeUndefined()
    })

    it('does nothing extra for an ordinary event', async () => {
      const { store, running, next } = await open()
      const history = vi.spyOn((await import('~/services/api/registry')).getApi().workflows, 'history')

      store.applyEvent(env('history.appended', { workflow_id: running.id, event: { seq: next, ts: NOW, type: 'signal_received', step_id: null, attempt: null, data: { name: 'x' } } }))

      expect(history).not.toHaveBeenCalled()
    })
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

describe('telemetry store, one queue', () => {
  it('asks for the chosen queue, keeps its latency out of the all-queue ticks, and goes back to all', async () => {
    install()
    const store = useTelemetryStore()
    await store.load('1m')
    expect(store.summary!.queues).toBeTruthy()
    const queue = store.summary!.queues![0]!
    const all = store.summary!.latency.p99.at(-1)!.v

    await store.selectQueue(queue)
    expect(store.summary!.queue).toBe(queue)
    const own = store.summary!.latency.p99.map((p) => p.v)
    expect(own.at(-1)).not.toBe(all)
    expect(store.kpis.p99_ms).toBe(Math.round(own.at(-1)!))

    const size = store.summary!.latency.p99.length
    const tick = (extra: object, ts = NOW + 5000) => (env('metrics.tick', { ts, kpis: { ...store.kpis, p99_ms: 9999, throughput_per_sec: 7 }, latency: { p50: 1, p95: 2, p99: 3 }, ...extra }) as Extract<RealtimeEvent, { type: 'metrics.tick' }>).data

    store.applyTick(tick({})) // the server sent no numbers per queue: the all-queue ones are not this queue's
    expect(store.summary!.latency.p99).toHaveLength(size)
    expect(store.summary!.latency.p99.at(-1)!.v).toBe(own.at(-1))
    expect(store.kpis.p99_ms).toBe(Math.round(own.at(-1)!))
    expect(store.kpis.throughput_per_sec).toBe(7) // the rest of the tick still applies

    store.applyTick(tick({ latency_by_queue: { [queue]: { p50: 11, p95: 22, p99: 33 }, other: { p50: 1, p95: 1, p99: 1 } } }, NOW + 10_000))
    expect(store.summary!.latency.p99).toHaveLength(size) // one in, oldest out
    expect(store.summary!.latency.p50.at(-1)).toEqual({ t: NOW + 10_000, v: 11 })
    expect(store.summary!.latency.p99.at(-1)).toEqual({ t: NOW + 10_000, v: 33 })
    expect(store.kpis.p99_ms).toBe(33)

    store.applyTick(tick({ latency_by_queue: { other: { p50: 1, p95: 1, p99: 1 } } }, NOW + 20_000)) // this queue ran nothing lately
    expect(store.summary!.latency.p99.at(-1)!.v).toBe(33) // no new point...
    expect(store.kpis.p99_ms).toBeNull() // ...and, like the server's summary, no p99

    store.applyTick(tick({ latency_by_queue: {} }, NOW + 25_000)) // nothing ran anywhere: still no prototype lookups
    expect(store.kpis.p99_ms).toBeNull()

    await store.selectQueue(null)
    expect(store.summary!.queue).toBeUndefined()
    expect(store.summary!.latency.p99.at(-1)!.v).toBe(all)
    store.applyTick(tick({ latency_by_queue: { [queue]: { p50: 11, p95: 22, p99: 33 } } }, NOW + 30_000))
    expect(store.summary!.latency.p99.at(-1)!.v).toBe(3) // back on all queues: the tick's own numbers
  })

  it('keeps showing all queues when the request for one fails, and when the server cannot filter', async () => {
    install()
    const store = useTelemetryStore()
    await store.load('1m')
    const api = getApi()
    const original = api.telemetry.summary
    api.telemetry.summary = () => Promise.reject(new Error('down'))
    await store.selectQueue('default')
    expect(store.queue).toBeNull()
    expect(store.error).toBe('down')

    api.telemetry.summary = async (w) => { const { queue: _q, queues: _qs, ...old } = await original(w); return old } // an older server: no echo
    await store.selectQueue('default')
    expect(store.queue).toBeNull()
    api.telemetry.summary = original
  })

  it('ignores another queue\'s numbers while the answer for a different chart is still loading', async () => {
    install()
    const store = useTelemetryStore()
    await store.load('1m')
    const queue = store.summary!.queues![0]!
    await store.selectQueue(queue)
    const own = store.summary!.latency.p99.at(-1)!.v

    void store.selectQueue(null) // asked for, not here yet: the summary on screen is still the queue's
    const tick = env('metrics.tick', { ts: NOW + 5000, kpis: { ...store.kpis, p99_ms: 9999 }, latency: { p50: 1, p95: 2, p99: 3 } })
    store.applyTick((tick as Extract<RealtimeEvent, { type: 'metrics.tick' }>).data)
    expect(store.summary!.latency.p99.at(-1)!.v).toBe(own)
    expect(store.kpis.p99_ms).not.toBe(9999)
  })

  it('never confuses a queue named like an object property with a missing one', async () => {
    install()
    const store = useTelemetryStore()
    await store.load('1m')
    const api = getApi()
    const original = api.telemetry.summary
    api.telemetry.summary = async (w, q) => ({ ...(await original(w, q)), queue: 'constructor' })
    await store.selectQueue('constructor')
    const size = store.summary!.latency.p99.length
    const last = store.summary!.latency.p99.at(-1)
    const data = (env('metrics.tick', { ts: NOW + 5000, kpis: store.kpis, latency: { p50: 1, p95: 2, p99: 3 }, latency_by_queue: { default: { p50: 1, p95: 2, p99: 3 } } }) as Extract<RealtimeEvent, { type: 'metrics.tick' }>).data
    store.applyTick(data)
    expect(store.summary!.latency.p99).toHaveLength(size)
    expect(store.summary!.latency.p99.at(-1)).toEqual(last)
    expect(store.kpis.p99_ms).toBeNull()
    api.telemetry.summary = original
  })

  it('does not hand a queue\'s numbers to a chart of all queues that is about to switch', async () => {
    install()
    const store = useTelemetryStore()
    await store.load('1m')
    const before = store.summary!.latency.p99.at(-1)!.v
    void store.selectQueue('default') // asked for, not here yet: the chart on screen is still of all queues
    const data = (env('metrics.tick', { ts: NOW + 5000, kpis: store.kpis, latency: { p50: 1, p95: 2, p99: 3 }, latency_by_queue: { default: { p50: 11, p95: 22, p99: 33 } } }) as Extract<RealtimeEvent, { type: 'metrics.tick' }>).data
    store.applyTick(data)
    expect(store.summary!.latency.p99.at(-1)!.v).toBe(3)
    expect(before).not.toBe(3)
  })

  it('shows nothing for a queue the server has not seen run jobs', async () => {
    install()
    const store = useTelemetryStore()
    await store.selectQueue('nope')
    expect(store.summary!.latency.p99).toEqual([])
    expect(store.kpis.p99_ms).toBeNull()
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
