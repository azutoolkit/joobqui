// Mirrors the JSON of JoobQ Pro's workflow engine (Crystal enums serialize as snake_case).

export type WorkflowStatus = 'pending' | 'running' | 'completed' | 'failed' | 'terminated' | 'cancelled' | 'timed_out' | 'continued_as_new'

export type StepStatus =
  | 'pending'
  | 'scheduled'
  | 'running'
  | 'waiting' // a signal step waiting for its signal
  | 'retry_wait' // failed, waiting for its retry timer
  | 'completed'
  | 'failed'
  | 'skipped'
  | 'cancelled' // its cancellation scope was cancelled before it finished (counts as finished)

export type StepKind = 'activity' | 'signal' | 'timer' | 'child_workflow' | 'compensation'

/** Statuses the UI shows as a step colour; `compensated` is derived (see derive-state). */
export type StepDisplayStatus = StepStatus | 'compensated' | 'timed_out'

export interface PolyglotFrame {
  file: string
  line: number
  function: string
}

export interface StepError {
  type: string
  message: string
  retryable: boolean
  sdk_language?: string | null
  stack_frames?: PolyglotFrame[] | null
  raw_stacktrace?: string | null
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
  /** The cancellation scope the step belongs to (needs `workflow_scopes`). */
  scope?: string | null
}

/** The build a run is pinned to: the compatibility set whose workers may run it, and the build that was current when it was pinned. */
export interface WorkflowBuild {
  set: string
  id: string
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
  /** Search attributes as stored; values of names that look secret are `[redacted]`, sealed ones `[encrypted]`. Absent on servers without `search_attributes`. */
  attributes?: AttributeValues
  /** Position in the continue-as-new chain (1 for a run that never continued). */
  run?: number
  root_id?: string
  continued_from?: string | null
  continued_to?: string | null
  /** Set on runs a workflow schedule started. */
  schedule?: RunSchedule | null
  /** Null: not pinned, any worker runs it. Absent on servers without `workflow_build_ids`. */
  build?: WorkflowBuild | null
}

export type AttributeValue = string | number | boolean
export type AttributeValues = Record<string, AttributeValue>

export interface RunSchedule {
  schedule_id: string
  /** The nominal fire time, Unix ms (null when the engine did not record one). */
  scheduled_at: number | null
  trigger: 'schedule' | 'buffered' | 'manual' | 'backfill' | null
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
  /** The run's own updates, oldest first. */
  updates?: WorkflowUpdate[]
  /** The version each declared change was fixed at for this run. */
  versions?: Record<string, number>
  /** The cancellation scopes in the definition's order (needs `workflow_scopes`). */
  scopes?: WorkflowScope[]
  /** Whether the workers of the pinned build are there; null when the run is not pinned or the store could not say. */
  build_status?: BuildStatus | null
}

export interface BuildStatus {
  workers: number
  backlog: number
  /** The run is open and no worker of its set is alive. */
  waiting: boolean
}

export type ScopeStatus = 'not_started' | 'running' | 'completed' | 'cancelling' | 'cancelled'

export interface WorkflowScope {
  id: string
  /** Shielded cleanup: it still runs when the workflow is cancelled, times out or fails, and cannot be cancelled by itself. */
  non_cancellable: boolean
  timeout_ms: number | null
  status: ScopeStatus
  steps: string[]
  started_at: number | null
  closed_at: number | null
  /** Free text, masked by the server. */
  cancel_reason: string | null
  cancel_trigger: 'cancel' | 'timeout' | null
  /** A compensation failed, so the scope ended without undoing everything. */
  compensation_incomplete: boolean
  failed_compensation: string | null
}

export type UpdateStatus = 'accepted' | 'rejected' | 'completed' | 'failed'

export interface WorkflowUpdate {
  id: string
  name: string
  status: UpdateStatus
  input: unknown
  result: unknown
  error: StepError | null
  /** For a rejection: validation_failed, unknown_update, workflow_closed, workflow_unwinding or unknown_validator. */
  reason: string | null
  message: string | null
  accepted_at: number | null
  closed_at: number | null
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
  | 'search_attributes_upserted'
  | 'version_marked'
  | 'definition_changed'
  | 'workflow_continued_as_new'
  | 'update_accepted'
  | 'update_rejected'
  | 'update_completed'
  | 'scope_started'
  | 'scope_completed'
  | 'scope_cancel_requested'
  | 'scope_cancelled'
  | 'step_cancelled'
  | 'build_pinned'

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

/** A workflow name a run can be started under: registered by the server or by a worker (`GET /workflow-definitions`). */
export interface WorkflowDefinitionName {
  name: string
}

/** There can be thousands of names, so they are searched (`q`, part of a name in any case) and read a page at a time. */
export interface WorkflowDefinitionQuery {
  q?: string
  cursor?: string
  limit?: number
}

export interface WorkflowDefinitionPage {
  items: WorkflowDefinitionName[]
  next_cursor: string | null
  /** Every name that matches, not just this page. */
  total: number
  /** The server lists only the first names it found: narrow the search to see the others. */
  truncated: boolean
}

export interface StartWorkflowRequest {
  name: string
  input?: unknown
  id?: string
  /** Every name must be registered and every value of its type (needs `search_attributes`). */
  search_attributes?: AttributeValues
  /** A registered build id: the run is pinned to that build's set instead of the workflow's default (needs `workflow_build_ids`). */
  build?: string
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
