import { defineStore } from 'pinia'
import { computed, ref } from 'vue'
import { getApi } from '~/services/api/registry'
import type { JobInfo, JobOutcome, JobState, ListedState } from '~/types/job'
import { createLatest } from '~/utils/latest'
import { handled, mergeOutcomes, noOutcome } from '~/utils/job-outcome'

/** Jids per call; the server accepts up to 500. */
const CHUNK = 100
const PAGE = 50

/** One job list at a time (a state, and a queue where it matters) with selection and bulk retry / delete. */
export const useJobStore = defineStore('jobs', () => {
  const environmentApi = getApi()
  const state = ref<ListedState>('delayed')
  const queue = ref<string | null>(null)
  const items = ref<JobInfo[]>([])
  const cursor = ref<string | null>(null)
  const total = ref<number | null>(null)
  const truncated = ref(false)
  const loading = ref(false)
  const loaded = ref(false)
  const error = ref<string | null>(null)
  const selected = ref(new Set<string>())
  const bulk = ref<{ label: string; done: number; total: number } | null>(null)

  const begin = createLatest()

  /** Waiting jobs belong to one queue, so the list waits for one to be named. */
  const needsQueue = computed(() => state.value === 'waiting' && queue.value === null)

  async function load(reset = true): Promise<void> {
    if (needsQueue.value) {
      items.value = []
      cursor.value = null
      total.value = null
      loaded.value = true
      return
    }
    loading.value = true
    const current = begin()
    try {
      const page = await environmentApi.jobs.list({ state: state.value, queue: queue.value ?? undefined, cursor: reset ? undefined : (cursor.value ?? undefined), limit: PAGE })
      if (!current()) return
      items.value = reset ? page.items : [...items.value, ...page.items]
      cursor.value = page.next_cursor
      total.value = page.total
      truncated.value = page.truncated
      loaded.value = true
      error.value = null
    } catch (e) {
      if (current()) error.value = e instanceof Error ? e.message : 'Could not load jobs'
    } finally {
      if (current()) loading.value = false
    }
  }

  /** Switches the list; the previous one's rows and selection must not linger under the new heading. */
  function show(next: ListedState, nextQueue: string | null): Promise<void> {
    state.value = next
    queue.value = nextQueue
    items.value = []
    cursor.value = null
    selected.value = new Set()
    loaded.value = false
    return load(true)
  }

  function toggle(jid: string): void {
    const next = new Set(selected.value)
    next.has(jid) ? next.delete(jid) : next.add(jid)
    selected.value = next
  }

  function selectAll(on: boolean): void {
    selected.value = on ? new Set(items.value.map((j) => j.jid)) : new Set()
  }

  /**
   * Runs `act` over chunks of jids. After each chunk the rows the server dealt with (done, or already gone) leave the
   * list; rows it refused or that changed stay. A failed chunk stops the run and rethrows, with the earlier chunks kept.
   */
  async function bulkOperation(label: string, jids: string[], act: (state: JobState, queue: string | undefined, chunk: string[]) => Promise<JobOutcome>): Promise<JobOutcome> {
    const sum = noOutcome()
    selected.value = new Set()
    bulk.value = { label, done: 0, total: jids.length }
    try {
      for (let i = 0; i < jids.length; i += CHUNK) {
        const chunk = jids.slice(i, i + CHUNK)
        const outcome = await act(state.value, queue.value ?? undefined, chunk)
        mergeOutcomes(sum, outcome)
        const gone = new Set(handled(outcome, chunk))
        items.value = items.value.filter((j) => !gone.has(j.jid))
        bulk.value = { label, done: Math.min(i + CHUNK, jids.length), total: jids.length }
      }
    } finally {
      bulk.value = null
      if (sum.succeeded > 0 && total.value !== null) total.value = Math.max(0, total.value - sum.succeeded)
    }
    return sum
  }

  /** Delayed and retrying jobs run now; waiting and processing ones are refused by the server and reported as `unsupported`. */
  const retry = (jids: string[]) => bulkOperation('Retrying', jids, (s, q, chunk) => environmentApi.jobs.retry({ state: s, queue: q }, chunk))
  const remove = (jids: string[]) => bulkOperation('Deleting', jids, (s, q, chunk) => environmentApi.jobs.delete({ state: s, queue: q }, chunk))

  return { state, queue, items, cursor, total, truncated, loading, loaded, error, selected, bulk, needsQueue, load, show, toggle, selectAll, retry, remove }
})
