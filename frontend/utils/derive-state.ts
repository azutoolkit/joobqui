import type { AttributeValues, HistoryEvent, ScopeStatus, StepError, StepView, UpdateStatus, WorkflowBuild, WorkflowDetail, WorkflowScope, WorkflowUpdate } from '~/types/workflow'

const COMPENSATION_PREFIX = 'compensate:'

const blank = (step: StepView): StepView => ({
  ...step,
  status: 'pending',
  attempt: 0,
  child_id: null,
  input: null,
  output: null,
  error: null,
  started_at: null,
  closed_at: null,
  compensated: false,
})

const asError = (data: Record<string, unknown> | null): StepError => ({
  type: String(data?.type ?? 'error'),
  message: String(data?.message ?? ''),
  retryable: data?.retryable !== false,
})

/**
 * Rebuilds the workflow as it was after `upTo` events by folding the history over the
 * (static) topology in `base`. Mirrors the engine's State#apply, so the time-travel
 * view and the server never disagree about what a history means.
 */
export function deriveStateAt(base: WorkflowDetail, events: HistoryEvent[], upTo: number): WorkflowDetail {
  const steps = new Map(base.steps.map((s) => [s.id, blank(s)]))
  const compensations = new Map<string, StepView>()
  const state: WorkflowDetail = {
    ...base,
    status: 'pending',
    seq: 0,
    closed_at: null,
    output: null,
    failure: null,
    cancel_requested: false,
    cancel_trigger: 'cancel',
    compensating: false,
    compensation_incomplete: false,
    continued_to: null,
  }

  const step = (id: string): StepView => {
    const existing = steps.get(id) ?? compensations.get(id)
    if (existing) return existing
    const created: StepView = { ...blank(base.steps[0] ?? ({} as StepView)), id, kind: 'compensation', depends_on: [], activity: null, signal: null, max_attempts: 1 }
    compensations.set(id, created)
    return created
  }

  // Attributes, versions and updates are folded only when the history speaks of them; otherwise the server's detail stands.
  let attributes: AttributeValues | null = null
  const versions: Record<string, number> = {}
  let sawVersion = false
  const updates = new Map<string, WorkflowUpdate>()
  const updateOf = (data: Record<string, unknown> | null, ts: number): WorkflowUpdate => {
    const id = String(data?.update_id ?? '')
    const existing = updates.get(id)
    if (existing) return existing
    const created: WorkflowUpdate = { id, name: String(data?.name ?? ''), status: 'accepted', input: data?.input ?? null, result: null, error: null, reason: null, message: null, accepted_at: ts, closed_at: null }
    updates.set(id, created)
    return created
  }

  // Scopes start from the definition (not started) and follow the scope events; a scope only a history mentions is added.
  const scopes = new Map<string, WorkflowScope>((base.scopes ?? []).map((s) => [s.id, { ...s, status: 'not_started' as ScopeStatus, started_at: null, closed_at: null, cancel_reason: null, cancel_trigger: null, compensation_incomplete: false, failed_compensation: null }]))
  let sawScope = false
  const scopeOf = (id: string): WorkflowScope => {
    const existing = scopes.get(id)
    if (existing) return existing
    const created: WorkflowScope = { id, non_cancellable: false, timeout_ms: null, status: 'not_started', steps: [], started_at: null, closed_at: null, cancel_reason: null, cancel_trigger: null, compensation_incomplete: false, failed_compensation: null }
    scopes.set(id, created)
    return created
  }
  // In a look into the past a run is unpinned until the history pins it; live, the server's detail stands unless the history says otherwise.
  let pinned: WorkflowBuild | null | undefined = base.build !== undefined && Number.isFinite(upTo) ? null : undefined
  const trigger = (v: unknown): 'cancel' | 'timeout' => (v === 'timeout' ? 'timeout' : 'cancel')

  for (const event of events) {
    if (event.seq > upTo) break
    const data = event.data
    state.seq = event.seq
    switch (event.type) {
      case 'scope_started': {
        const s = scopeOf(String(data?.scope_id))
        sawScope = true
        if (s.status === 'not_started') Object.assign(s, { status: 'running', started_at: event.ts })
        break
      }
      case 'scope_completed':
        sawScope = true
        Object.assign(scopeOf(String(data?.scope_id)), { status: 'completed', closed_at: event.ts })
        break
      case 'scope_cancel_requested': {
        const s = scopeOf(String(data?.scope_id))
        sawScope = true
        Object.assign(s, { status: 'cancelling', cancel_reason: typeof data?.reason === 'string' ? data.reason : null, cancel_trigger: trigger(data?.trigger) })
        break
      }
      case 'scope_cancelled': {
        const s = scopeOf(String(data?.scope_id))
        sawScope = true
        Object.assign(s, { status: 'cancelled', closed_at: event.ts, compensation_incomplete: data?.compensation_incomplete === true, failed_compensation: typeof data?.failed_compensation === 'string' ? data.failed_compensation : null })
        break
      }
      case 'step_cancelled':
        Object.assign(step(event.step_id!), { status: 'cancelled', closed_at: event.ts })
        break
      case 'build_pinned':
        pinned = data?.build_id ? { set: String(data.build_set), id: String(data.build_id) } : null
        break
      case 'workflow_started':
        state.status = 'running'
        state.started_at = event.ts
        state.input = data?.input ?? null
        if (data?.build_id) pinned = { set: String(data.build_set), id: String(data.build_id) }
        if (data?.search_attributes && typeof data.search_attributes === 'object') attributes = { ...(data.search_attributes as AttributeValues) }
        break
      case 'search_attributes_upserted': {
        attributes = { ...(attributes ?? {}), ...((data?.set as AttributeValues | undefined) ?? {}) }
        for (const name of (data?.remove as string[] | undefined) ?? []) delete attributes[name]
        break
      }
      case 'version_marked':
        versions[String(data?.change_id)] = Number(data?.version)
        sawVersion = true
        break
      case 'definition_changed':
        if (typeof data?.def_hash === 'string') state.def_hash = data.def_hash
        break
      case 'workflow_continued_as_new':
        Object.assign(state, { status: 'continued_as_new', closed_at: event.ts, continued_to: String(data?.new_run_id ?? state.continued_to ?? '') || null })
        break
      case 'update_accepted':
        updateOf(data, event.ts)
        break
      case 'update_rejected': {
        const u = updateOf(data, event.ts)
        Object.assign(u, { status: 'rejected' as UpdateStatus, reason: (data?.reason as string) ?? null, message: (data?.message as string) ?? null, accepted_at: null, closed_at: event.ts })
        break
      }
      case 'update_completed': {
        const u = updateOf(data, event.ts)
        Object.assign(u, { status: (data?.status === 'failed' ? 'failed' : 'completed') as UpdateStatus, result: data?.result ?? null, error: data?.error ? asError(data.error as Record<string, unknown>) : null, closed_at: event.ts })
        break
      }
      case 'step_scheduled': {
        const s = step(event.step_id!)
        s.attempt = event.attempt ?? 1
        s.activity = (data?.activity as string) ?? s.activity
        s.signal = (data?.signal as string) ?? s.signal
        s.input = data?.input ?? null
        s.error = null
        s.status = data?.kind === 'signal' ? 'waiting' : 'scheduled'
        break
      }
      case 'step_started': {
        const s = step(event.step_id!)
        s.status = 'running'
        s.started_at = event.ts
        break
      }
      case 'step_completed': {
        const s = step(event.step_id!)
        s.status = 'completed'
        s.output = data?.output ?? null
        s.closed_at = event.ts
        if (event.step_id!.startsWith(COMPENSATION_PREFIX)) {
          const original = steps.get(event.step_id!.slice(COMPENSATION_PREFIX.length))
          if (original) original.compensated = true
        }
        break
      }
      case 'step_failed':
        Object.assign(step(event.step_id!), { status: 'failed', error: asError(data), closed_at: event.ts })
        break
      case 'step_timed_out':
        Object.assign(step(event.step_id!), {
          status: 'failed',
          error: { type: 'timeout', message: String(data?.kind ?? 'deadline'), retryable: true },
          closed_at: event.ts,
        })
        break
      case 'step_retrying':
        step(event.step_id!).status = 'retry_wait'
        break
      case 'step_skipped':
        Object.assign(step(event.step_id!), { status: 'skipped', closed_at: event.ts })
        break
      case 'timer_started':
        Object.assign(step(event.step_id!), { status: 'running', attempt: 1, started_at: event.ts })
        break
      case 'timer_fired': {
        const s = steps.get(String(data?.timer_id))
        if (s && s.status === 'running') Object.assign(s, { status: 'completed', closed_at: event.ts })
        break
      }
      case 'child_workflow_started':
        Object.assign(step(event.step_id!), {
          status: 'running',
          attempt: event.attempt ?? 1,
          child_id: String(data?.child_id ?? ''),
          started_at: event.ts,
        })
        break
      case 'child_workflow_completed': {
        const s = step(event.step_id!)
        s.closed_at = event.ts
        if (data?.status === 'completed') Object.assign(s, { status: 'completed', output: data?.output ?? null })
        else Object.assign(s, { status: 'failed', error: { type: `child_${data?.status}`, message: `child ${s.child_id} ${data?.status}`, retryable: false } })
        break
      }
      case 'workflow_cancel_requested':
        if (!state.cancel_requested && data?.trigger === 'timeout') state.cancel_trigger = 'timeout' // the first request decides
        state.cancel_requested = true
        break
      case 'compensation_started':
        state.compensating = true
        break
      case 'compensation_failed':
        state.compensation_incomplete = true
        break
      case 'workflow_completed':
        Object.assign(state, { status: 'completed', closed_at: event.ts, output: data?.output ?? null })
        break
      case 'workflow_failed':
        Object.assign(state, { status: 'failed', closed_at: event.ts, failure: data?.error ? asError(data.error as Record<string, unknown>) : state.failure })
        break
      case 'workflow_terminated':
        Object.assign(state, { status: 'terminated', closed_at: event.ts })
        break
      case 'workflow_cancelled':
        Object.assign(state, { status: 'cancelled', closed_at: event.ts })
        break
      case 'workflow_timed_out':
        Object.assign(state, { status: 'timed_out', closed_at: event.ts })
        break
      default:
        break // signal_received, step_heartbeat: no visible state change
    }
  }

  // Live, the server's detail stands; only a look into the past is rebuilt from the history.
  if (Number.isFinite(upTo)) {
    if (attributes) state.attributes = attributes
    if (sawVersion) state.versions = versions
    if (updates.size > 0) state.updates = [...updates.values()]
    if (base.scopes || sawScope) {
      // A scope still cancelling when the workflow ended reads cancelled.
      const ended = state.closed_at !== null
      state.scopes = [...scopes.values()].map((s) => (ended && s.status === 'cancelling' ? { ...s, status: 'cancelled' as ScopeStatus, closed_at: state.closed_at } : s))
    }
  }
  if (pinned !== undefined) state.build = pinned // the history is authoritative for the pin, live too: a re-pin arrives as an event
  state.compensating &&= state.closed_at === null // a closed run is no longer undoing anything
  state.steps = [...steps.values()]
  state.compensations = [...compensations.values()]
  // A cancelled step counts as finished.
  state.steps_done = state.steps.filter((s) => s.status === 'completed' || s.status === 'skipped' || s.status === 'cancelled').length
  return state
}
