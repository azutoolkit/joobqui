import { defineStore } from 'pinia'
import { createLatest } from '~/utils/latest'
import { computed, ref } from 'vue'
import { getApi } from '~/services/api/registry'
import type { PurgeTarget } from '~/services/api/contract'
import type { RealtimeEvent } from '~/types/events'
import type { BulkOutcome, DlqEntry, QueueInfo, Throttle } from '~/types/queue'
import { withOptimistic } from '~/utils/optimistic'

const CHUNK = 100
const emptyOutcome = (): BulkOutcome => ({ succeeded: 0, missing: [], unredrivable: [], conflicted: [] })

export const useQueueStore = defineStore('queues', () => {
  const environmentApi = getApi()
  const queues = ref<QueueInfo[]>([])
  const loaded = ref(false)
  const error = ref<string | null>(null)

  const dlq = ref<DlqEntry[]>([])
  const dlqCursor = ref<string | null>(null)
  const dlqQueue = ref<string | null>(null)
  const dlqLoading = ref(false)
  const dlqLoaded = ref(false)
  const dlqStale = ref(false)
  const selected = ref(new Set<string>())
  /** Progress of a running bulk operation. */
  const bulk = ref<{ label: string; done: number; total: number } | null>(null)

  const totals = computed(() => ({
    size: queues.value.reduce((n, q) => n + q.size, 0),
    processing: queues.value.reduce((n, q) => n + q.processing, 0),
    dead: queues.value.reduce((n, q) => n + q.dead, 0),
    throughput: queues.value.reduce((n, q) => n + q.throughput, 0),
  }))
  const allPaused = computed(() => queues.value.length > 0 && queues.value.every((q) => q.paused))

  const byName = (name: string) => queues.value.find((q) => q.name === name)

  function patch(name: string, change: Partial<QueueInfo>): void {
    queues.value = queues.value.map((q) => (q.name === name ? { ...q, ...change } : q))
  }

  async function load(): Promise<void> {
    try {
      queues.value = await environmentApi.queues.list()
      error.value = null
      loaded.value = true
    } catch (e) {
      error.value = e instanceof Error ? e.message : 'Could not load queues'
    }
  }

  // ---- queue commands (optimistic: the UI moves first, and snaps back on failure) -------------------

  function setPaused(name: string, paused: boolean): Promise<void> {
    const before = byName(name)?.paused ?? false
    return withOptimistic({
      apply: () => patch(name, { paused }),
      commit: () => (paused ? environmentApi.queues.pause(name) : environmentApi.queues.resume(name)),
      // A newer command or realtime event may have moved on; only undo our own change.
      rollback: () => byName(name)?.paused === paused && patch(name, { paused: before }),
    })
  }

  function setConcurrency(name: string, concurrency: number): Promise<void> {
    const before = byName(name)?.concurrency ?? concurrency
    return withOptimistic({
      apply: () => patch(name, { concurrency }),
      commit: () => environmentApi.queues.setConcurrency(name, concurrency),
      rollback: () => byName(name)?.concurrency === concurrency && patch(name, { concurrency: before }),
    })
  }

  const sameThrottle = (a: Throttle | null | undefined, b: Throttle | null) =>
    a === b || (a != null && b != null && a.limit === b.limit && a.period_ms === b.period_ms && a.source === b.source)

  /** A console throttle (SDK workers only). The server refuses (409) a queue the JoobQ configuration throttles. */
  function setThrottle(name: string, limit: number, periodMs: number): Promise<void> {
    const before = byName(name)?.throttle ?? null
    const throttle: Throttle = { limit, period_ms: periodMs, source: 'console' }
    return withOptimistic({
      apply: () => patch(name, { throttle }),
      commit: () => environmentApi.queues.setThrottle(name, limit, periodMs),
      rollback: () => sameThrottle(byName(name)?.throttle, throttle) && patch(name, { throttle: before }),
    })
  }

  function clearThrottle(name: string): Promise<void> {
    const before = byName(name)?.throttle ?? null
    return withOptimistic({
      apply: () => patch(name, { throttle: null }),
      commit: () => environmentApi.queues.clearThrottle(name),
      rollback: () => byName(name)?.throttle === null && patch(name, { throttle: before }),
    })
  }

  function clear(name: string): Promise<void> {
    const before = byName(name)?.size ?? 0
    return withOptimistic({
      apply: () => patch(name, { size: 0 }),
      commit: () => environmentApi.queues.clear(name),
      rollback: () => byName(name)?.size === 0 && patch(name, { size: before }),
    })
  }

  /** Pauses (or resumes) every queue; returns the names whose command failed. */
  async function setAllPaused(paused: boolean): Promise<string[]> {
    if (!loaded.value) await load()
    const targets = queues.value.filter((q) => q.paused !== paused).map((q) => q.name)
    const results = await Promise.allSettled(targets.map((name) => setPaused(name, paused)))
    return targets.filter((_, i) => results[i]!.status === 'rejected')
  }

  // ---- dead-letter queue ------------------------------------------------------------------------------

  const beginDlq = createLatest()

  async function loadDlq(reset = true): Promise<void> {
    dlqLoading.value = true
    const current = beginDlq()
    try {
      const page = await environmentApi.dlq.list({ queue: dlqQueue.value ?? undefined, cursor: reset ? undefined : (dlqCursor.value ?? undefined), limit: 50 })
      if (!current()) return
      dlq.value = reset ? page.items : [...dlq.value, ...page.items]
      dlqCursor.value = page.next_cursor
      dlqLoaded.value = true
      dlqStale.value = false
      error.value = null
    } catch (e) {
      if (current()) error.value = e instanceof Error ? e.message : 'Could not load the dead-letter queue'
    } finally {
      if (current()) dlqLoading.value = false
    }
  }

  function setDlqQueue(name: string | null): Promise<void> {
    dlqQueue.value = name
    dlq.value = [] // another queue's rows must not linger
    selected.value = new Set()
    return loadDlq(true)
  }

  function toggle(jid: string): void {
    const next = new Set(selected.value)
    next.has(jid) ? next.delete(jid) : next.add(jid)
    selected.value = next
  }

  function selectAll(on: boolean): void {
    selected.value = on ? new Set(dlq.value.map((e) => e.jid)) : new Set()
  }

  /**
   * Runs `act` over chunks of jids with the rows removed up front. Rows the server did not
   * handle (missing, unredrivable, conflicted) or whose chunk failed come back afterwards.
   */
  async function bulkOperation(label: string, jids: string[], act: (chunk: string[]) => Promise<BulkOutcome>): Promise<BulkOutcome> {
    const removed = new Map(dlq.value.filter((e) => jids.includes(e.jid)).map((e) => [e.jid, e]))
    dlq.value = dlq.value.filter((e) => !removed.has(e.jid))
    selected.value = new Set()
    bulk.value = { label, done: 0, total: jids.length }

    const total = emptyOutcome()
    let failure: unknown = null
    for (let i = 0; i < jids.length && failure === null; i += CHUNK) {
      const chunk = jids.slice(i, i + CHUNK)
      try {
        const outcome = await act(chunk)
        total.succeeded += outcome.succeeded
        total.missing.push(...outcome.missing)
        total.unredrivable.push(...outcome.unredrivable)
        total.conflicted.push(...outcome.conflicted)
        for (const jid of [...outcome.unredrivable, ...outcome.conflicted]) removed.get(jid) && dlq.value.push(removed.get(jid)!)
        for (const jid of chunk) removed.delete(jid)
        bulk.value = { label, done: Math.min(i + CHUNK, jids.length), total: jids.length }
      } catch (e) {
        failure = e
      }
    }
    // Whatever was not processed (a failed chunk and everything after it) is still in the DLQ.
    if (failure) dlq.value.push(...[...removed.values()])
    dlq.value.sort((a, b) => b.failed_at - a.failed_at)
    bulk.value = null
    void load() // per-queue dead counts (and the sidebar badge) changed
    if (failure) throw failure
    return total
  }

  const redrive = (jids: string[]) => bulkOperation('Re-driving', jids, (chunk) => environmentApi.dlq.redrive(chunk))
  const purge = (jids: string[]) => bulkOperation('Purging', jids, (chunk) => environmentApi.dlq.purge({ jids: chunk }))

  /** Purge everything for a queue (or all queues) in one server-side operation. */
  async function purgeAll(queue: string | null): Promise<BulkOutcome> {
    const target: PurgeTarget = { queue, all: true }
    const outcome = await environmentApi.dlq.purge(target)
    await Promise.all([loadDlq(true), load()])
    return outcome
  }

  // ---- realtime ----------------------------------------------------------------------------------------------

  /** Folds one job event into a queue's counters; `load()` resynchronises any drift. */
  function bump(name: string, delta: Partial<Pick<QueueInfo, 'size' | 'processing' | 'dead'>>): void {
    const q = byName(name)
    if (!q) return
    patch(name, {
      size: Math.max(0, q.size + (delta.size ?? 0)),
      processing: Math.max(0, q.processing + (delta.processing ?? 0)),
      dead: Math.max(0, q.dead + (delta.dead ?? 0)),
    })
  }

  function applyEvent(event: RealtimeEvent): void {
    switch (event.type) {
      case 'queue.paused':
        return patch(event.data.queue, { paused: true })
      case 'queue.resumed':
        return patch(event.data.queue, { paused: false })
      case 'queue.resized':
        return patch(event.data.queue, { concurrency: event.data.concurrency })
      case 'queue.throttled':
        return patch(event.data.queue, { throttle: { limit: event.data.limit, period_ms: event.data.period_ms, source: 'console' } })
      case 'queue.unthrottled':
        // Only a console throttle can be removed; a configured one stays whatever arrives.
        return byName(event.data.queue)?.throttle?.source === 'config' ? undefined : patch(event.data.queue, { throttle: null })
      case 'job.enqueued':
        return bump(event.data.queue, { size: 1 })
      case 'job.started':
        return bump(event.data.queue, { size: -1, processing: 1 })
      case 'job.completed':
      case 'job.retrying':
        return bump(event.data.queue, { processing: -1 })
      case 'job.failed':
        return bump(event.data.queue, { processing: -1 })
      case 'job.dead':
        bump(event.data.queue, { processing: -1, dead: 1 })
        if (bulk.value === null) dlqStale.value = true
        return
      default:
    }
  }

  return {
    queues, loaded, error, totals, allPaused, byName,
    dlq, dlqCursor, dlqQueue, dlqLoading, dlqLoaded, dlqStale, selected, bulk,
    load, setPaused, setConcurrency, setThrottle, clearThrottle, clear, setAllPaused,
    loadDlq, setDlqQueue, toggle, selectAll, redrive, purge, purgeAll, applyEvent,
  }
})
