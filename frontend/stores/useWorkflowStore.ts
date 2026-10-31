import { defineStore } from 'pinia'
import { computed, ref, shallowRef } from 'vue'
import { getApi } from '~/services/api/registry'
import type { RealtimeEvent } from '~/types/events'
import type { HistoryEvent, HistoryEventType, StartWorkflowRequest, StepView, WorkflowDefinitionName, WorkflowDefinitionPage, WorkflowDetail, WorkflowStatus, WorkflowSummary } from '~/types/workflow'
import type { AttributeCondition, MigrateRequest, MigrateResult, ReplayResult, RunChain, RunRepinRequest, RunRepinResult, UpdateOutcome, UpdateRequest, UpsertAttributes, UpsertResult } from '~/types/workflowFeatures'
import { deriveStateAt } from '~/utils/derive-state'
import { hasAttributeFilter, toAttributeQuery } from '~/utils/searchFilters'
import { useWorkflowAttributeStore } from '~/stores/useWorkflowAttributeStore'
import { createLatest } from '~/utils/latest'
import { DEFINITIONS_PAGE } from '~/utils/definitions'
import { isTrimmed } from '~/utils/trimmed'

export interface WorkflowFilters {
  status: '' | WorkflowStatus
  name: string
  search: string
  /** Search-attribute conditions (all must hold); only the valid ones are sent. */
  conditions: AttributeCondition[]
  /** Only runs pinned to this build or set id (needs `workflow_build_ids`); the server refuses it together with attribute filters, so those win. */
  build: string
}

const HISTORY_PAGE = 200
/** Waits before each retry of the fetch that replaces a trimmed event with the whole one. */
const WHOLE_RETRY_MS = [1000, 3000]
const isOptimistic = (e: HistoryEvent) => e.data?.optimistic === true

export const useWorkflowStore = defineStore('workflows', () => {
  const environmentApi = getApi()
  // ---- list -----------------------------------------------------------------------------------
  const items = ref<WorkflowSummary[]>([])
  const cursor = ref<string | null>(null)
  const filters = ref<WorkflowFilters>({ status: '', name: '', search: '', conditions: [], build: '' })
  /** With attribute filters: how many runs the engine found among the candidates it looked at, and whether there may be more. */
  const matched = ref<number | null>(null)
  const truncated = ref(false)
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
      const attributes = f.conditions.length ? toAttributeQuery(f.conditions, useWorkflowAttributeStore().items) : {}
      const page = await environmentApi.workflows.list({
        status: f.status || undefined, name: f.name || undefined,
        // The server refuses a text search together with attribute filters, so the attribute filters win.
        search: hasAttributeFilter(attributes) ? undefined : f.search || undefined,
        build: hasAttributeFilter(attributes) ? undefined : f.build || undefined,
        ...attributes, cursor: reset ? undefined : (cursor.value ?? undefined), limit: 50,
      })
      if (!fresh()) return
      items.value = reset ? page.items : [...items.value, ...page.items]
      cursor.value = page.next_cursor
      matched.value = hasAttributeFilter(attributes) ? (page.matched ?? null) : null
      truncated.value = hasAttributeFilter(attributes) && page.truncated === true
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
  /** The continue-as-new chain of the open workflow (null until loaded, or when the server has no such feature). */
  const chain = ref<RunChain | null>(null)
  /** Whether to ask for the chain at all: false on a server without `continue_as_new` (set by the page, which knows the capabilities). */
  const chainEnabled = ref(true)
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
      chain.value = null
      scrubSeq.value = null
      selectedStepId.value = null
    }
    const fresh = beginOpen()
    try {
      const [detail, history, runs] = await Promise.all([environmentApi.workflows.get(id), fullHistory(id), loadChain(id)])
      if (!fresh()) return false
      current.value = detail
      events.value = history
      // A failed read of the chain (a 429 or a 5xx) keeps the one on screen during a background refresh.
      chain.value = runs === undefined ? (silent ? chain.value : null) : runs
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

  /** The chain of runs; a server without the feature, or a failure, simply leaves the chain out. */
  async function loadChain(id: string): Promise<RunChain | null | undefined> {
    if (!chainEnabled.value) return null
    try {
      return await environmentApi.workflows.runs(id)
    } catch {
      return undefined
    }
  }

  /** Reads the whole history, one page at a time. */
  async function fullHistory(id: string): Promise<HistoryEvent[]> {
    const all: HistoryEvent[] = []
    for (;;) {
      const page = await environmentApi.workflows.history(id, all[all.length - 1]?.seq ?? 0, HISTORY_PAGE)
      all.push(...page)
      if (page.length < HISTORY_PAGE) return all
    }
  }

  function close(): void {
    beginOpen() // invalidates any request still in flight
    current.value = null
    events.value = []
    chain.value = null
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

  const terminate = (id: string, reason?: string) => withProvisional('workflow_terminated', null, { reason }, () => environmentApi.workflows.terminate(id, reason))
  const cancel = (id: string, reason?: string) => withProvisional('workflow_cancel_requested', null, { reason }, () => environmentApi.workflows.cancel(id, reason))
  const retryStep = (id: string, stepId: string) => {
    const step = current.value?.steps.find((s) => s.id === stepId)
    return withProvisional('step_retrying', stepId, { next_attempt: (step?.attempt ?? 0) + 1 }, () => environmentApi.workflows.retryStep(id, stepId))
  }
  const redrive = async (id: string) => {
    const next = await environmentApi.workflows.redrive(id)
    listStale.value = true
    return next
  }
  const signal = (id: string, name: string, payload?: unknown) => environmentApi.workflows.signal(id, name, payload)
  const query = (id: string, name: string) => environmentApi.workflows.query(id, name)
  const start = async (request: StartWorkflowRequest) => {
    const started = await environmentApi.workflows.start(request)
    listStale.value = true
    return started
  }

  // ---- registered workflows: the names a run can be started under -----------------------------------------------
  // There can be thousands of names, so the list is a search (`definitionsQuery`) read a page at a time.
  const definitions = ref<WorkflowDefinitionName[]>([])
  /** Every name that matches the search, not only the ones loaded. */
  const definitionsTotal = ref(0)
  const definitionsCursor = ref<string | null>(null)
  /** The server lists only the first names it found. */
  const definitionsTruncated = ref(false)
  /** What is typed in the filter box. */
  const definitionsQuery = ref('')
  /** The search the names shown answer: it follows `definitionsQuery` only once the answer has arrived, and "Load more" continues it. */
  const definitionsApplied = ref('')
  /** How many names are registered, whatever the search (the last unfiltered answer). */
  const definitionsOverall = ref(0)
  const definitionsLoaded = ref(false)
  const definitionsLoading = ref(false)
  /** The last load failed; the names already shown are kept. */
  const definitionsFailed = ref(false)
  const beginDefinitions = createLatest()
  const beginSuggest = createLatest()

  /** The first page of the names that match `definitionsQuery`, or with `reset` false the next page, added to the ones shown. */
  async function loadDefinitions(reset = true): Promise<void> {
    if (!reset && !definitionsCursor.value) return
    const current = beginDefinitions()
    definitionsLoading.value = true
    try {
      const asked = reset ? definitionsQuery.value.trim() : definitionsApplied.value
      const page = await environmentApi.workflows.definitions({ q: asked || undefined, cursor: reset ? undefined : (definitionsCursor.value ?? undefined), limit: DEFINITIONS_PAGE })
      if (!current()) return
      // The server pages through a list it rebuilds every few seconds, so a name registered in between can show up on two pages.
      const shown = new Set(definitions.value.map((d) => d.name))
      definitions.value = reset ? page.items : [...definitions.value, ...page.items.filter((d) => !shown.has(d.name))]
      definitionsApplied.value = asked
      if (!asked) definitionsOverall.value = page.total
      definitionsTotal.value = page.total
      definitionsCursor.value = page.next_cursor
      definitionsTruncated.value = page.truncated
      definitionsFailed.value = false
      definitionsLoaded.value = true
    } catch {
      if (current()) definitionsFailed.value = true
    } finally {
      if (current()) definitionsLoading.value = false
    }
  }

  /** A few names that match what is being typed, for the Start dialog; null when the answer is out of date or the call failed. */
  async function suggestDefinitions(q: string, limit = 8): Promise<WorkflowDefinitionPage | null> {
    const current = beginSuggest()
    try {
      const page = await environmentApi.workflows.definitions({ q: q.trim() || undefined, limit })
      return current() ? page : null
    } catch {
      return null
    }
  }

  // ---- lifecycle: attributes, continue-as-new, replay, migration, updates ---------------------------------------

  /** Changes the open run's attributes; the answer names the run that changed, which differs from `id` after a continue-as-new. */
  async function upsertAttributes(id: string, change: UpsertAttributes): Promise<UpsertResult> {
    const result = await environmentApi.workflows.upsertAttributes(id, change)
    listStale.value = true
    return result
  }

  async function continueAsNew(id: string, input?: unknown): Promise<WorkflowSummary> {
    const next = await environmentApi.workflows.continueAsNew(id, input)
    listStale.value = true
    return next
  }

  const replay = (id: string): Promise<ReplayResult> => environmentApi.workflows.replay(id)

  async function migrate(id: string, request: MigrateRequest): Promise<MigrateResult> {
    const result = await environmentApi.workflows.migrate(id, request)
    if (result.migrated) listStale.value = true
    return result
  }

  const sendUpdate = (id: string, name: string, request: UpdateRequest): Promise<UpdateOutcome> => environmentApi.workflows.update(id, name, request)
  const updateStatus = (id: string, updateId: string): Promise<UpdateOutcome> => environmentApi.workflows.updateStatus(id, updateId)

  // ---- scopes and builds ----------------------------------------------------------------------------------------

  /** Cancels a scope of an open run; the page reads the run again afterwards (the history says what happened). */
  const cancelScope = (id: string, scope: string, reason?: string): Promise<void> => environmentApi.workflows.cancelScope(id, scope, reason)

  async function repin(id: string, request: RunRepinRequest): Promise<RunRepinResult> {
    const result = await environmentApi.workflows.repin(id, request)
    listStale.value = true
    return result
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
        const whole = (await environmentApi.workflows.history(id, trimmed.seq - 1, 1))[0]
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
    items, cursor, filters, matched, truncated, listLoading, listLoaded, listStale, error, counts, loadList,
    chain, chainEnabled, upsertAttributes, continueAsNew, replay, migrate, sendUpdate, updateStatus, cancelScope, repin,
    current, events, detailLoading, detailError, selectedStepId, scrubSeq, maxSeq, live, view, selectedStep, isOpen,
    open, close, terminate, cancel, retryStep, redrive, signal, query, start, applyEvent,
    definitions, definitionsTotal, definitionsCursor, definitionsTruncated, definitionsQuery, definitionsApplied, definitionsOverall, definitionsLoaded, definitionsLoading, definitionsFailed,
    loadDefinitions, suggestDefinitions,
  }
})
