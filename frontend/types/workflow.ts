// Mirrors the JSON of joobq-pro's workflow engine (Crystal enums serialize as snake_case).

export type WorkflowStatus = 'pending' | 'running' | 'completed' | 'failed' | 'terminated' | 'cancelled' | 'timed_out'

export type StepStatus =
  | 'pending'
  | 'scheduled'
  | 'running'
  | 'waiting' // a signal step waiting for its signal
  | 'retry_wait' // failed, waiting for its retry timer
  | 'completed'
  | 'failed'
  | 'skipped'

export type StepKind = 'activity' | 'signal' | 'timer' | 'child_workflow' | 'compensation'

/** Statuses the UI shows as a step colour; `compensated` is derived (see derive-state). */
export type StepDisplayStatus = StepStatus | 'compensated' | 'timed_out'

export interface StepError {
  type: string
  message: string
  retryable: boolean
}

export interface StepView {
  id: string
  kind: StepKind
  status: StepStatus
  depends_on: string[]
  attempt: number
  activity: string | null
  signal: string | null
  child_id: string | null
  input: unknown
  output: unknown
  error: StepError | null
  started_at: number | null
  closed_at: number | null
  /** Set when this step's work was undone by a compensation. */
  compensated: boolean
  max_attempts: number
}

export interface WorkflowSummary {
  id: string
  name: string
  status: WorkflowStatus
  started_at: number
  closed_at: number | null
  def_hash: string
  seq: number
  parent_id: string | null
  steps_total: number
  steps_done: number
}

export interface WorkflowDetail extends WorkflowSummary {
  input: unknown
  output: unknown
  failure: StepError | null
  cancel_requested: boolean
  /** What asked the workflow to stop: an operator, or its own timeout. Absent on older servers. */
  cancel_trigger?: 'cancel' | 'timeout'
  compensating: boolean
  compensation_incomplete: boolean
  steps: StepView[]
  compensations: StepView[]
  /** Named queries the definition exposes. */
  queries: string[]
}

export type HistoryEventType =
  | 'workflow_started'
  | 'workflow_completed'
  | 'workflow_failed'
  | 'workflow_terminated'
  | 'workflow_cancel_requested'
  | 'workflow_cancelled'
  | 'workflow_timed_out'
  | 'step_scheduled'
  | 'step_started'
  | 'step_heartbeat'
  | 'step_completed'
  | 'step_failed'
  | 'step_retrying'
  | 'step_skipped'
  | 'step_timed_out'
  | 'timer_started'
  | 'timer_fired'
  | 'signal_received'
  | 'child_workflow_started'
  | 'child_workflow_completed'
  | 'compensation_started'
  | 'compensation_failed'

export interface HistoryEvent {
  seq: number
  ts: number
  type: HistoryEventType
  step_id: string | null
  attempt: number | null
  /** An event announced over the live stream may arrive trimmed: see `utils/trimmed.ts`. */
  data: Record<string, unknown> | null
}

/** One entry of a JSON-patch-like diff between two workflow states. */
export interface DiffOp {
  op: 'add' | 'remove' | 'replace'
  path: string
  value?: unknown
  old?: unknown
}

export interface StartWorkflowRequest {
  name: string
  input?: unknown
  id?: string
}

export type BulkWorkflowAction = 'terminate' | 'cancel' | 'signal' | 'redrive'

/** Name the runs (`ids`, at most 200), or select by filter with `all_matching` and a `limit` (at most 500). */
export interface BulkWorkflowRequest {
  action: BulkWorkflowAction
  ids?: string[]
  all_matching?: boolean
  limit?: number
  status?: WorkflowStatus
  name?: string
  search?: string
  dry_run?: boolean
  /** For terminate and cancel. */
  reason?: string
  /** The signal's name and payload, for the signal action. */
  signal?: string
  payload?: unknown
}

export interface BulkProblem {
  id: string
  reason: string
}

/** What a bulk call did; in a dry run `ids` are the runs it would act on and nothing was done. */
export interface BulkWorkflowResult {
  action: BulkWorkflowAction
  dry_run: boolean
  matched: number
  truncated: boolean
  ids: string[]
  succeeded: number
  missing: string[]
  conflicted: BulkProblem[]
  failed: BulkProblem[]
  unattempted: string[]
}

export const MAX_BULK_IDS = 200
