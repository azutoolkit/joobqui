import type { HistoryEvent, StepError, StepView, WorkflowDetail } from '~/types/workflow'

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
  }

  const step = (id: string): StepView => {
    const existing = steps.get(id) ?? compensations.get(id)
    if (existing) return existing
    const created: StepView = { ...blank(base.steps[0] ?? ({} as StepView)), id, kind: 'compensation', depends_on: [], activity: null, signal: null, max_attempts: 1 }
    compensations.set(id, created)
    return created
  }

  for (const event of events) {
    if (event.seq > upTo) break
    const data = event.data
    state.seq = event.seq
    switch (event.type) {
      case 'workflow_started':
        state.status = 'running'
        state.started_at = event.ts
        state.input = data?.input ?? null
        break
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

  state.compensating &&= state.closed_at === null // a closed run is no longer undoing anything
  state.steps = [...steps.values()]
  state.compensations = [...compensations.values()]
  state.steps_done = state.steps.filter((s) => s.status === 'completed' || s.status === 'skipped').length
  return state
}
