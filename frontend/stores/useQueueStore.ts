import { defineStore } from 'pinia'
import { computed, ref } from 'vue'
import { getApi } from '~/services/api/registry'
import type { PurgeTarget } from '~/services/api/contract'
import type { RealtimeEvent } from '~/types/events'
import type { BulkOutcome, DlqEntry, QueueInfo } from '~/types/queue'
import { withOptimistic } from '~/utils/optimistic'

const CHUNK = 100
const emptyOutcome = (): BulkOutcome => ({ succeeded: 0, missing: [], unredrivable: [], conflicted: [] })

export const useQueueStore = defineStore('queues', () => {
  const queues = ref<QueueInfo[]>([])
  const loading = ref(false)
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
    loading.value = true
    try {
      queues.value = await getApi().queues.list()
      error.value = null
      loaded.value = true
    } catch (e) {
      error.value = e instanceof Error ? e.message : 'Could not load queues'
    } finally {
      loading.value = false
    }
  }

  // ---- queue commands (optimistic: the UI moves first, and snaps back on failure) -------------------

  function setPaused(name: string, paused: boolean): Promise<void> {
    const before = byName(name)?.paused ?? false
    return withOptimistic({
      apply: () => patch(name, { paused }),
      commit: () => (paused ? getApi().queues.pause(name) : getApi().queues.resume(name)),
      rollback: () => patch(name, { paused: before }),
    })
  }

  function setConcurrency(name: string, concurrency: number): Promise<void> {
    const before = byName(name)?.concurrency ?? concurrency
    return withOptimistic({
      apply: () => patch(name, { concurrency }),
      commit: () => getApi().queues.setConcurrency(name, concurrency),
      rollback: () => patch(name, { concurrency: before }),
    })
  }

  function clear(name: string): Promise<void> {
    const before = byName(name)?.size ?? 0
    return withOptimistic({
      apply: () => patch(name, { size: 0 }),
      commit: () => getApi().queues.clear(name),
      rollback: () => patch(name, { size: before }),
    })
  }

  /** Pauses (or resumes) every queue; returns the names whose command failed. */
  async function setAllPaused(paused: boolean): Promise<string[]> {
    const results = await Promise.allSettled(queues.value.filter((q) => q.paused !== paused).map((q) => setPaused(q.name, paused).then(() => q.name)))
    return results.flatMap((r, i) => (r.status === 'rejected' ? [queues.value.filter((q) => q.paused !== paused)[i]?.name ?? ''] : []))
  }

  // ---- dead-letter queue ------------------------------------------------------------------------------

  async function loadDlq(reset = true): Promise<void> {
    if (reset) {
      dlqCursor.value = null
      dlq.value = []
    }
    dlqLoading.value = true
    try {
      const page = await getApi().dlq.list({ queue: dlqQueue.value ?? undefined, cursor: dlqCursor.value ?? undefined, limit: 50 })
      dlq.value = reset ? page.items : [...dlq.value, ...page.items]
      dlqCursor.value = page.next_cursor
      dlqLoaded.value = true
      dlqStale.value = false
      error.value = null
    } catch (e) {
      error.value = e instanceof Error ? e.message : 'Could not load the dead-letter queue'
    } finally {
      dlqLoading.value = false
    }
  }

  function setDlqQueue(name: string | null): Promise<void> {
    dlqQueue.value = name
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
    if (failure) throw failure
    return total
  }

  const redrive = (jids: string[]) => bulkOperation('Re-driving', jids, (chunk) => getApi().dlq.redrive(chunk))
  const purge = (jids: string[]) => bulkOperation('Purging', jids, (chunk) => getApi().dlq.purge({ jids: chunk }))

  /** Purge everything for a queue (or all queues) in one server-side operation. */
  async function purgeAll(queue: string | null): Promise<BulkOutcome> {
    const target: PurgeTarget = { queue, all: true }
    const outcome = await getApi().dlq.purge(target)
    await loadDlq(true)
    return outcome
  }

  // ---- realtime ----------------------------------------------------------------------------------------------

  function applyEvent(event: RealtimeEvent): void {
    switch (event.type) {
      case 'queue.paused':
        return patch(event.data.queue, { paused: true })
      case 'queue.resumed':
        return patch(event.data.queue, { paused: false })
      case 'queue.resized':
        return patch(event.data.queue, { concurrency: event.data.concurrency })
      case 'job.dead':
        dlqStale.value = true
        return
      default:
    }
  }

  return {
    queues, loading, loaded, error, totals, allPaused, byName,
    dlq, dlqCursor, dlqQueue, dlqLoading, dlqLoaded, dlqStale, selected, bulk,
    load, setPaused, setConcurrency, clear, setAllPaused,
    loadDlq, setDlqQueue, toggle, selectAll, redrive, purge, purgeAll, applyEvent,
  }
})
