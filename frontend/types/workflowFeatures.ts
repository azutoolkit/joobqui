import type { AttributeValue, AttributeValues, HistoryEvent, StepError, WorkflowStatus } from './workflow'

// ---- search attributes ------------------------------------------------------------------------------------

export type AttributeType = 'keyword' | 'int' | 'float' | 'bool' | 'time'

export interface AttributeDef {
  name: string
  type: AttributeType
  /** Set by the engine only (`schedule_id`, `scheduled_at`); cannot be written. */
  system: boolean
  /** The name looks secret: its values are hidden and it cannot be used in a filter. */
  masked: boolean
}

export interface AttributeLimits {
  max_per_workflow: number
  max_registered: number
  max_keyword_bytes: number
  max_conditions: number
  max_scan: number
}

export interface AttributeCatalog {
  items: AttributeDef[]
  limits: AttributeLimits
}

export const DEFAULT_ATTRIBUTE_LIMITS: AttributeLimits = { max_per_workflow: 20, max_registered: 100, max_keyword_bytes: 256, max_conditions: 8, max_scan: 5000 }

export type FilterOp = 'eq' | 'prefix' | 'range'

/** One condition of a search; `value` is for eq and prefix, `from` and `to` (either may be empty) for range. */
export interface AttributeCondition {
  name: string
  op: FilterOp
  value: string
  from: string
  to: string
}

/** What `GET /workflows` takes for attributes: each is repeated once per condition. */
export interface AttributeQuery {
  eq?: string[]
  range?: string[]
  prefix?: string[]
}

export interface UpsertAttributes {
  set?: AttributeValues
  remove?: string[]
}

export interface UpsertResult {
  /** The run that changed; it differs from the one asked about after a continue-as-new. */
  id: string
  attributes: AttributeValues
}

// ---- runs, replay, migration, updates --------------------------------------------------------------------

export interface RunInfo {
  id: string
  run: number
  status: WorkflowStatus
  started_at: number
  closed_at: number | null
  /** The open run (or the last one). */
  current: boolean
}

export interface RunChain {
  items: RunInfo[]
  /** Only the newest 200 runs are listed. */
  truncated: boolean
}

export type DivergenceKind = 'mismatch' | 'unexpected' | 'unknown_step' | 'unsupported_version' | 'definition_mismatch' | 'invalid_event'

export interface Divergence {
  index: number
  seq: number
  kind: DivergenceKind
  reason: string
  recorded: HistoryEvent | null
  expected: HistoryEvent | null
}

export interface ReplayResult {
  ok: boolean
  events: number
  status: WorkflowStatus
  divergence: Divergence | null
}

export interface MigrateRequest {
  force?: boolean
  dry_run?: boolean
}

export interface MigrateResult {
  migrated: boolean
  /** Definition hashes. */
  from: string
  to: string
  replay: ReplayResult
}

export interface UpdateOutcome {
  update_id: string
  name: string
  status: 'accepted' | 'rejected' | 'completed' | 'failed'
  result: unknown
  error: StepError | null
  reason: string | null
  message: string | null
}

export interface UpdateRequest {
  input?: unknown
  update_id?: string
  /** How long to wait for the answer, 100 to 30000 ms. */
  timeout_ms?: number
}

// ---- workflow schedules ----------------------------------------------------------------------------------------

export type OverlapPolicy = 'skip' | 'buffer_one' | 'allow_all' | 'cancel_previous'
export type WorkflowScheduleStatus = 'active' | 'paused' | 'completed'
export type ScheduleOutcome = 'started' | 'skipped' | 'buffered' | 'missed' | 'triggered'

export interface WorkflowSchedule {
  id: string
  workflow: string
  status: WorkflowScheduleStatus
  cron: string | null
  interval_ms: number | null
  timezone: string
  overlap: OverlapPolicy
  catchup_window_ms: number
  jitter_ms: number
  max_runs: number | null
  start_at: number | null
  end_at: number | null
  paused: boolean
  input: unknown
  search_attributes: AttributeValues
  note: string | null
  created_at: number
  updated_at: number
  /** Null while paused or completed. */
  next_run: number | null
  upcoming: number[]
  last_run: number | null
  last_started_at: number | null
  last_workflow_id: string | null
  last_outcome: ScheduleOutcome | null
  running_workflow_id: string | null
  runs: number
  skipped: number
  missed: number
  buffered: number | null
  completed: boolean
}

/** The body of create (all fields) and update (all but `id`; omitted keeps, null clears an optional one). */
export interface WorkflowScheduleInput {
  id?: string
  workflow?: string
  cron?: string | null
  interval_ms?: number | null
  timezone?: string
  input?: unknown
  overlap?: OverlapPolicy
  catchup_window_ms?: number
  jitter_ms?: number
  max_runs?: number | null
  start_at?: number | string | null
  end_at?: number | string | null
  paused?: boolean
  search_attributes?: Record<string, AttributeValue>
  note?: string | null
}

export interface TriggerResult {
  outcome: 'started' | 'skipped' | 'buffered'
  workflow_id: string | null
}

export interface BackfillRequest {
  /** Unix ms or RFC 3339. */
  from: number | string
  to: number | string
  overlap?: OverlapPolicy
}

export interface BackfillResult {
  from: number
  to: number
  /** Runs this call started. */
  count: number
  runs: string[]
  /** Fire times that already had a run. */
  existing: number
  /** Fire times the overlap policy left out. */
  skipped: number
}

export interface SchedulerStatus {
  /** This API server runs a scheduler. */
  in_process: boolean
  /** Some process holds the scheduler lease; false means nothing is firing schedules. */
  leader_alive: boolean
  lease_ms_left: number | null
}

export interface WorkflowRetention {
  enabled: boolean
  days: number | null
  batch: number
  interval_minutes: number
  last_run: { at: number; removed: number } | null
  total_removed: number
}
