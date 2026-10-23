import { defineStore } from 'pinia'
import { computed, ref, shallowRef } from 'vue'
import { getApi } from '~/services/api/registry'
import type { RealtimeEvent } from '~/types/events'
import type { HistoryEvent, HistoryEventType, StartWorkflowRequest, StepView, WorkflowDetail, WorkflowStatus, WorkflowSummary } from '~/types/workflow'
import { deriveStateAt } from '~/utils/derive-state'
import { createLatest } from '~/utils/latest'
import { isTrimmed } from '~/utils/trimmed'

export interface WorkflowFilters {
  status: '' | WorkflowStatus
  name: string
  search: string
}

const HISTORY_PAGE = 200
/** Waits before each retry of the fetch that replaces a trimmed event with the whole one. */
const WHOLE_RETRY_MS = [1000, 3000]
const isOptimistic = (e: HistoryEvent) => e.data?.optimistic === true

export const useWorkflowStore = defineStore('workflows', () => {
  // ---- list -----------------------------------------------------------------------------------
  const items = ref<WorkflowSummary[]>([])
  const cursor = ref<string | null>(null)
  const filters = ref<WorkflowFilters>({ status: '', name: '', search: '' })
  const listLoading = ref(false)
  const listLoaded = ref(false)
  const listStale = ref(false)
  const error = ref<string | null>(null)

  const beginList = createLatest()
  const beginOpen = createLatest()

  async function loadList(reset = true): Promise<void> {
    listLoading.value = true
    const fresh = beginList()
    try {
      const f = filters.value
      const page = await getApi().workflows.list({
        status: f.status || undefined, name: f.name || undefined, search: f.search || undefined,
        cursor: reset ? undefined : (cursor.value ?? undefined), limit: 50,
      })
      if (!fresh()) return
      items.value = reset ? page.items : [...items.value, ...page.items]
      cursor.value = page.next_cursor
      listLoaded.value = true
      listStale.value = false
      error.value = null
    } catch (e) {
      if (fresh()) error.value = e instanceof Error ? e.message : 'Could not load workflows'
    } finally {
      if (fresh()) listLoading.value = false
    }
  }

  const counts = computed(() => {
    const c: Record<string, number> = {}
    for (const w of items.value) c[w.status] = (c[w.status] ?? 0) + 1
    return c
  })

  // ---- the open workflow ---------------------------------------------------------------------------
  /** Latest detail from the server: provides the (static) topology of the graph. */
  const current = shallowRef<WorkflowDetail | null>(null)
  const events = shallowRef<HistoryEvent[]>([])
  const detailLoading = ref(false)
  const detailError = ref<string | null>(null)
  const selectedStepId = ref<string | null>(null)
  /** null = follow the live state; a number = show the workflow as it was after that event. */
  const scrubSeq = ref<number | null>(null)

  const maxSeq = computed(() => events.value[events.value.length - 1]?.seq ?? 0)
  const live = computed(() => scrubSeq.value === null || scrubSeq.value >= maxSeq.value)
  /** What the UI shows: the history folded up to the scrubber (or fully, when live). */
  const view = computed<WorkflowDetail | null>(() =>
    current.value ? deriveStateAt(current.value, events.value, live.value ? Infinity : scrubSeq.value!) : null,
  )
  const selectedStep = computed<StepView | null>(() => {
    const v = view.value
    return v ? ([...v.steps, ...v.compensations].find((s) => s.id === selectedStepId.value) ?? null) : null
  })
  const isOpen = computed(() => view.value !== null && (view.value.status === 'running' || view.value.status === 'pending'))

  /** Loads a workflow; resolves false when it failed or a newer request superseded it. */
  async function open(id: string, silent = false): Promise<boolean> {
    if (!silent) {
      detailLoading.value = true
      current.value = null
      events.value = []
      scrubSeq.value = null
      selectedStepId.value = null
    }
    const fresh = beginOpen()
    try {
      const [detail, history] = await Promise.all([getApi().workflows.get(id), fullHistory(id)])
      if (!fresh()) return false
      current.value = detail
      events.value = history
      detailError.value = null
      return true
    } catch (e) {
      // A failed background refresh keeps the view that is already on screen.
      if (fresh() && !silent) detailError.value = e instanceof Error ? e.message : 'Could not load the workflow'
      return false
    } finally {
      if (fresh()) detailLoading.value = false
    }
  }

  /** Reads the whole history, one page at a time. */
  async function fullHistory(id: string): Promise<HistoryEvent[]> {
    const all: HistoryEvent[] = []
    for (;;) {
      const page = await getApi().workflows.history(id, all[all.length - 1]?.seq ?? 0, HISTORY_PAGE)
      all.push(...page)
      if (page.length < HISTORY_PAGE) return all
    }
  }

  function close(): void {
    beginOpen() // invalidates any request still in flight
    current.value = null
    events.value = []
    scrubSeq.value = null
    selectedStepId.value = null
    detailError.value = null
  }

  // ---- commands -----------------------------------------------------------------------------------------

  /** Adds a provisional event so the UI reacts at once; returns a function that withdraws it. */
  function addProvisional(type: HistoryEventType, step_id: string | null, data: Record<string, unknown> | null): () => void {
    const event: HistoryEvent = { seq: maxSeq.value + 1, ts: Date.now(), type, step_id, attempt: null, data: { ...data, optimistic: true } }
    events.value = [...events.value, event]
    return () => (events.value = events.value.filter((e) => e !== event))
  }

  async function withProvisional<T>(type: HistoryEventType, step_id: string | null, data: Record<string, unknown> | null, run: () => Promise<T>): Promise<T> {
    const withdraw = addProvisional(type, step_id, data)
    try {
      return await run()
    } catch (e) {
      withdraw()
      throw e
    }
  }

  const terminate = (id: string, reason?: string) => withProvisional('workflow_terminated', null, { reason }, () => getApi().workflows.terminate(id, reason))
  const cancel = (id: string, reason?: string) => withProvisional('workflow_cancel_requested', null, { reason }, () => getApi().workflows.cancel(id, reason))
  const retryStep = (id: string, stepId: string) => {
    const step = current.value?.steps.find((s) => s.id === stepId)
    return withProvisional('step_retrying', stepId, { next_attempt: (step?.attempt ?? 0) + 1 }, () => getApi().workflows.retryStep(id, stepId))
  }
  const redrive = async (id: string) => {
    const next = await getApi().workflows.redrive(id)
    listStale.value = true
    return next
  }
  const signal = (id: string, name: string, payload?: unknown) => getApi().workflows.signal(id, name, payload)
  const query = (id: string, name: string) => getApi().workflows.query(id, name)
  const start = async (request: StartWorkflowRequest) => {
    const started = await getApi().workflows.start(request)
    listStale.value = true
    return started
  }

  // ---- realtime ------------------------------------------------------------------------------------------------

  function applyEvent(event: RealtimeEvent): void {
    if (event.type === 'workflow.updated') {
      const { id, status, seq } = event.data
      const known = items.value.some((w) => w.id === id)
      // Events can arrive out of order; a status older than the one already shown is ignored.
      if (known) items.value = items.value.map((w) => (w.id === id && seq >= w.seq ? { ...w, status, seq, closed_at: status === 'running' ? null : (w.closed_at ?? event.ts) } : w))
      else if (!filters.value.status || filters.value.status === status) listStale.value = true
    } else if (event.type === 'history.appended' && current.value?.id === event.data.workflow_id) {
      appendHistory(event.data.event)
    }
  }

  function appendHistory(incoming: HistoryEvent): void {
    const list = events.value.filter((e) => !isOptimistic(e) || e.seq !== incoming.seq)
    const last = list[list.length - 1]?.seq ?? 0
    if (incoming.seq <= last) return // already have it
    if (incoming.seq === last + 1) {
      // Provisional events at later positions are superseded by the real stream.
      events.value = [...list.filter((e) => !isOptimistic(e)), incoming]
      if (isTrimmed(incoming)) void fetchWhole(incoming)
    } else if (current.value) {
      void open(current.value.id, true) // a gap: refetch rather than guess
    }
  }

  /** Swaps an event the server announced without its big payloads for the whole one, retrying a few times. */
  async function fetchWhole(trimmed: HistoryEvent): Promise<void> {
    const id = current.value?.id
    if (!id) return
    for (let attempt = 0; ; attempt++) {
      try {
        const whole = (await getApi().workflows.history(id, trimmed.seq - 1, 1))[0]
        if (current.value?.id !== id) return // another workflow is open now
        if (whole?.seq === trimmed.seq) replaceWhole(whole)
        return
      } catch (e) {
        if (current.value?.id !== id) return
        const wait = WHOLE_RETRY_MS[attempt]
        if (wait === undefined) {
          console.warn(`Could not load the full payload of event ${trimmed.seq}`, e)
          return
        }
        await new Promise((resolve) => setTimeout(resolve, wait))
        if (current.value?.id !== id) return
      }
    }
  }

  function replaceWhole(whole: HistoryEvent): void {
    if (events.value.some((e) => e.seq === whole.seq)) {
      events.value = events.value.map((e) => (e.seq === whole.seq && isTrimmed(e) ? whole : e))
    } else if (whole.seq === maxSeq.value + 1) {
      events.value = [...events.value, whole] // a reload that raced the announcement dropped it
    }
  }

  return {
    items, cursor, filters, listLoading, listLoaded, listStale, error, counts, loadList,
    current, events, detailLoading, detailError, selectedStepId, scrubSeq, maxSeq, live, view, selectedStep, isOpen,
    open, close, terminate, cancel, retryStep, redrive, signal, query, start, applyEvent,
  }
})
