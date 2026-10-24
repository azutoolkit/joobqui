import type { AttributeValue, AttributeValues, HistoryEvent, StepError, WorkflowBuild, WorkflowDetail, WorkflowStatus } from './workflow'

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
  /** Null (or absent on an older server) when no archive is configured. */
  archive?: ArchiveStatus | null
}

// ---- worker build ids -----------------------------------------------------------------------------------------

/** A compatibility set of builds: runs pinned to it are run only by its workers. */
export interface BuildSet {
  set: string
  /** Build ids registered in the set. */
  builds: string[]
  /** Workflows whose new runs start on the set; `*` stands for every workflow without a default of its own. */
  default_for: string[]
  /** True for the set the `workflow` of the request starts on. */
  current: boolean
  /** Open runs pinned to the set. */
  pinned: number
  /** Workers alive (they reported in the last 10 s). */
  workers: number
  /** Activities waiting on the set's queue. */
  backlog: number
  /** Backlog above 0 and no worker alive: runs pinned to the set wait. */
  stalled: boolean
}

export interface BuildSets {
  items: BuildSet[]
  /** At most 100 sets are listed. */
  truncated: boolean
}

export interface PinnedSet {
  set: string
  pinned: number
}

export interface PromoteResult {
  build: string
  set: string
  workflow: string
}

export interface RepinRequest {
  /** The build to move the runs to; left out: each run's own workflow default. */
  to?: string
  /** 1 to 200 (default 100). */
  limit?: number
}

export interface RepinResult {
  from: string
  to: string | null
  moved: number
  /** Left where they are: their workflow has no default build to go to, or the run is gone. */
  skipped: number
  /** Still pinned to the set, skipped ones included. */
  remaining: number
}

export interface RunRepinRequest {
  build?: string
  cascade?: boolean
}

export interface RunRepinResult {
  /** The run that was re-pinned (the chain's open run). */
  id: string
  /** False: it was already there. */
  moved: boolean
  build: WorkflowBuild | null
}

// ---- history archive -------------------------------------------------------------------------------------------

export interface ArchiveItem {
  /** The run id. */
  id: string
  archived_at: number
  bytes: number
  /** The file's header is damaged (its id is a digest): show it as damaged, do not link it. */
  unreadable: boolean
}

export interface ArchiveSummary {
  name: string
  def_hash: string
  status: WorkflowStatus
  run: number
  root_id: string
  continued_from: string | null
  continued_to: string | null
  parent_id: string | null
  started_at: number | null
  closed_at: number | null
  events: number
}

export interface ArchivedRun {
  id: string
  archived_at: number
  /** Payloads were stripped when it was archived: it cannot be replayed. */
  redacted: boolean
  summary: ArchiveSummary
  /** The final state without payloads; null when no state was kept. */
  detail: WorkflowDetail | null
  events: HistoryEvent[]
  events_total: number
  next_after_seq: number | null
}

export interface ArchiveFailure {
  id: string
  message: string
  at: number
}

/** `GET /workflow-retention` `archive`: null when no archive is configured. */
export interface ArchiveStatus {
  /** Same as `configured_here`. */
  enabled: boolean
  configured_here: boolean
  /** Some instance has run a pass with an archive; when this one has none, its retention passes are skipped. */
  configured_cluster: boolean
  /** The next four are null when `configured_here` is false. */
  redacted: boolean | null
  max_runs: number | null
  max_bytes: number | null
  runs: number | null
  archived_total: number
  /** Runs currently unarchived and still in Redis. */
  skipped_passes: number
  failures: number
  recent_failures: ArchiveFailure[]
}
