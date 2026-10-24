import { ApiError } from '~/types/api'
import type { BuildSet, RepinResult } from '~/types/workflowFeatures'
import type { BuildStatus, HistoryEvent, HistoryEventType, ScopeStatus, WorkflowBuild, WorkflowScope } from '~/types/workflow'
import { formatDuration, titleCase } from '~/utils/format'

// ---- worker builds ---------------------------------------------------------------------------------------------

/** Shown before the first promote or re-pin: an older process cannot read the `build_pinned` event a re-pin writes. */
export const ROLLING_DEPLOY_WARNING =
  'Upgrade every process first: workers, orchestrators, this API server and anything else that loads workflow histories. A process from before worker build ids cannot read the build_pinned event that promoting and re-pinning cause. Retiring a build cannot be undone.'

export const NEEDS_ADMIN = 'Needs the admin role'

/** The state of a set at a glance: what an operator should look at first. */
export type SetHealth = 'stalled' | 'ready' | 'drained' | 'active' | 'idle'

export function setHealth(set: BuildSet, stillPinned: boolean): SetHealth {
  if (set.stalled) return 'stalled'
  // Nothing is pinned and no workflow starts here: with workers alive it is a fresh deploy waiting to be promoted, without it is drained.
  if (!stillPinned && set.pinned === 0 && set.default_for.length === 0) return set.workers > 0 ? 'ready' : 'drained'
  return set.workers > 0 || set.pinned > 0 ? 'active' : 'idle'
}

export const SET_HEALTH_TEXT: Record<SetHealth, { label: string; help: (s: BuildSet) => string }> = {
  stalled: {
    label: 'Stalled',
    help: (s) => `${s.pinned} open ${s.pinned === 1 ? 'run is' : 'runs are'} pinned here, ${s.backlog} ${s.backlog === 1 ? 'activity is' : 'activities are'} waiting and no worker of this set is alive. The runs wait: no other build will run them. Start a worker of ${s.builds.join(' or ') || 'the set'}, or re-pin the runs.`,
  },
  ready: { label: 'Ready to promote', help: (s) => `${s.workers} ${s.workers === 1 ? 'worker is' : 'workers are'} alive and no run is pinned here, and no workflow starts on it. Promote a build of it to send new runs here, or stop its workers if it is not needed.` },
  drained: { label: 'Drained', help: () => 'No open run is pinned here, no workflow starts on it and no worker is alive: nothing depends on it.' },
  active: { label: 'Running', help: (s) => `${s.workers} ${s.workers === 1 ? 'worker is' : 'workers are'} alive.` },
  idle: { label: 'Idle', help: () => 'No worker and nothing waiting.' },
}

/** `?build=` for the workflow list: a set id or a build id. */
export const buildFilterNotice = (build: string): string =>
  `Only runs pinned to ${build} are shown, among the newest 1,000 runs of the chosen status. Older runs are not searched.`

export const BUILD_FILTER_CONFLICT = 'A build filter cannot be combined with attribute filters. Clear one of them first.'

/** A re-pin or promote target: every registered build, newest of each set first. */
/** The server lists a set's builds oldest first (no creation time is sent); the console shows the newest first. */
export const newestFirst = (builds: string[]): string[] => [...builds].reverse()

export function allBuilds(sets: BuildSet[]): { id: string; set: string }[] {
  return sets.flatMap((s) => newestFirst(s.builds).map((id) => ({ id, set: s.set })))
}

/** What a run's detail says about its pin, in words. */
export function pinSummary(build: WorkflowBuild | null | undefined, status: BuildStatus | null | undefined, open: boolean): { title: string; waiting: boolean; detail: string | null } {
  if (!build) return { title: 'Not pinned', waiting: false, detail: 'Any worker may run this workflow.' }
  const title = `Pinned to build ${build.id}`
  if (!status) return { title, waiting: false, detail: open ? 'The data store could not say whether the set has workers.' : null }
  if (status.waiting) {
    return {
      title,
      waiting: true,
      detail: `Waiting for a worker of build ${build.id}: no worker of set ${build.set} is alive${status.backlog ? `, and ${status.backlog} ${status.backlog === 1 ? 'activity is' : 'activities are'} queued` : ''}. Another build will not run it; start a worker of this build or re-pin the run.`,
    }
  }
  return { title, waiting: false, detail: `${status.workers} ${status.workers === 1 ? 'worker' : 'workers'} of set ${build.set} alive${status.backlog ? `, ${status.backlog} queued` : ''}.` }
}

export interface InUse {
  pinned: number
  workflow: string | null
}

/** `409 build_in_use` and its details, or null for any other error. */
export function buildInUse(error: unknown): InUse | null {
  if (!(error instanceof ApiError) || error.code !== 'build_in_use') return null
  const d = (error.details ?? {}) as { pinned?: unknown; workflow?: unknown }
  return { pinned: typeof d.pinned === 'number' ? d.pinned : 0, workflow: typeof d.workflow === 'string' ? d.workflow : null }
}

/** A forced retirement is still refused (409) for a build that is a workflow's default. */
export const forceCannotOverride = (use: InUse): boolean => use.workflow !== null

export function inUseText(build: string, use: InUse): string {
  const parts: string[] = []
  if (use.workflow) parts.push(`it is the last build of its set and that set is where new runs of ${use.workflow === '*' ? 'every workflow without a default' : use.workflow} start`)
  if (use.pinned > 0) parts.push(`${use.pinned} open ${use.pinned === 1 ? 'run is' : 'runs are'} pinned to its set`)
  const why = parts.length ? parts.join(' and ') : 'it is still in use'
  if (use.workflow !== null) return `Build ${build} is in use: ${why}. Forcing does not override a workflow's default: promote another build for ${use.workflow === '*' ? 'the * default' : use.workflow} first, then retire this one.`
  return `Build ${build} is in use: ${why}. Forcing the retirement leaves ${use.pinned > 0 ? 'those runs waiting for a worker until they are re-pinned' : 'new runs without a default build there'}.`
}

/** The running total of a bulk re-pin that takes several calls. */
export interface RepinProgress {
  from: string
  to: string | null
  moved: number
  skipped: number
  remaining: number
  calls: number
  /** What the last call moved: the loop goes on only while this is above 0. */
  lastMoved: number
}

export function foldRepin(previous: RepinProgress | null, result: RepinResult): RepinProgress {
  const same = previous && previous.from === result.from && previous.to === result.to
  return { from: result.from, to: result.to, moved: (same ? previous.moved : 0) + result.moved, skipped: result.skipped ?? 0, remaining: result.remaining, calls: (same ? previous.calls : 0) + 1, lastMoved: result.moved }
}

/** Asking again helps only while the last call moved something; `remaining` above 0 with nothing moved needs a target or a promoted default. */
export const repinCanContinue = (p: RepinProgress): boolean => p.remaining > 0 && p.lastMoved > 0

export function repinText(p: RepinProgress): string {
  const target = p.to ? `build ${p.to}` : "each workflow's default build"
  if (p.remaining === 0) return `Moved ${p.moved} ${p.moved === 1 ? 'run' : 'runs'} to ${target}. Nothing is pinned to ${p.from} any more: its workers can be stopped.`
  if (p.lastMoved === 0) return `Moved ${p.moved} ${p.moved === 1 ? 'run' : 'runs'} to ${target}. ${p.remaining} stay pinned${p.skipped ? ` (${p.skipped} skipped: their workflow has no default build to go to, or the run is gone)` : ''}. Choose a target build, or promote a default for those workflows, then start again.`
  return `Moved ${p.moved} so far to ${target}; ${p.remaining} still pinned${p.skipped ? `, ${p.skipped} skipped` : ''}. Continue to move the next batch.`
}

export function validateLimit(value: number): string | null {
  return Number.isInteger(value) && value >= 1 && value <= 200 ? null : 'Enter a whole number from 1 to 200'
}

// ---- cancellation scopes ------------------------------------------------------------------------------------------

/** A workflow name as the server reads it. */
export const WORKFLOW_NAME = /^[\w-]+$/

export const SCOPE_STATUS: Record<ScopeStatus, { label: string; tone: 'muted' | 'active' | 'success' | 'warning' | 'danger' }> = {
  not_started: { label: 'Not started', tone: 'muted' },
  running: { label: 'Running', tone: 'active' },
  completed: { label: 'Completed', tone: 'success' },
  cancelling: { label: 'Cancelling', tone: 'warning' },
  cancelled: { label: 'Cancelled', tone: 'danger' },
}

export const SHIELDED_TEXT = 'Non-cancellable: this cleanup still runs when the workflow is cancelled, times out or fails, and cannot be cancelled on its own.'

export const REASON_MAX = 500

/** Characters, not UTF-16 units: the server counts characters. */
export const charCount = (text: string): number => [...text].length

export function validateReason(reason: string): string | null {
  const n = charCount(reason)
  return n > REASON_MAX ? `At most ${REASON_MAX} characters (${n} given)` : null
}

/** Why the Cancel scope button is off, or null when it may be pressed. */
export function scopeCancelBlock(scope: WorkflowScope, run: { open: boolean; cancelRequested: boolean; live: boolean }, canOperate: boolean): string | null {
  if (!canOperate) return 'Needs the operator role'
  if (scope.non_cancellable) return SHIELDED_TEXT
  if (!run.live) return 'Viewing the past: return to live to act'
  if (!run.open) return 'The workflow has finished: there is nothing to cancel'
  if (run.cancelRequested) return 'The workflow is being cancelled already'
  if (scope.status === 'completed' || scope.status === 'cancelled') return `The scope is ${scope.status}: there is nothing to cancel`
  if (scope.status === 'cancelling') return 'The scope is already being cancelled'
  return null
}

/** The counterpart of the server's masking of obviously secret `key=value` pairs; the console only previews it. */
export function maskReason(text: string): string {
  return text.replace(/\b([\w.-]*(?:pass(?:word)?|secret|token|key|auth|cookie|credential)[\w.-]*)\s*[=:]\s*\S+/gi, '$1=[redacted]').slice(0, 200)
}

export function scopeTrigger(scope: WorkflowScope): string {
  if (!scope.cancel_trigger) return ''
  return scope.cancel_trigger === 'timeout' ? 'by its timeout' : 'by an operator'
}

export function scopeTimeout(scope: WorkflowScope): string {
  return scope.timeout_ms === null ? 'none' : formatDuration(scope.timeout_ms)
}

/** A refused scope cancel in words, by status code and error code. */
export function scopeCancelFailure(error: unknown): { title: string; description?: string; refresh: boolean } {
  if (error instanceof ApiError) {
    if (error.status === 404 || error.code === 'not_found') return { title: 'The scope no longer exists', description: 'The run or its scope was not found.', refresh: true }
    if (error.status === 409 || error.code === 'conflict') return { title: 'Nothing to cancel', description: 'The workflow or the scope has finished or is already being cancelled. Asking twice is safe.', refresh: true }
    if (error.code === 'scope_not_cancellable') return { title: 'This scope cannot be cancelled', description: SHIELDED_TEXT, refresh: false }
    if (error.status === 422) return { title: 'The request was refused', description: error.message, refresh: false }
  }
  return { title: 'Could not cancel the scope', description: error instanceof Error ? error.message : undefined, refresh: false }
}

// ---- history events -------------------------------------------------------------------------------------------------

const LABELS: Partial<Record<HistoryEventType, string>> = {
  scope_started: 'Scope started',
  scope_completed: 'Scope completed',
  scope_cancel_requested: 'Scope cancel requested',
  scope_cancelled: 'Scope cancelled',
  step_cancelled: 'Step cancelled',
  build_pinned: 'Build pinned',
}

export const eventLabel = (type: string): string => LABELS[type as HistoryEventType] ?? titleCase(type)

const text = (v: unknown): string => (typeof v === 'string' ? v : '')

/** One line about an event that the type alone does not say; empty for most. */
export function eventNote(event: HistoryEvent): string {
  const d = event.data
  if (!d) return ''
  switch (event.type) {
    case 'scope_started':
    case 'scope_completed':
      return `scope ${text(d.scope_id)}`
    case 'scope_cancel_requested':
      return `scope ${text(d.scope_id)}, ${d.trigger === 'timeout' ? 'timed out' : 'cancelled by an operator'}${text(d.reason) ? `: ${text(d.reason)}` : ''}`
    case 'scope_cancelled':
      return `scope ${text(d.scope_id)}${d.compensation_incomplete ? `, a compensation failed${text(d.failed_compensation) ? ` (${text(d.failed_compensation)})` : ''}` : d.compensated ? ', undone' : ''}`
    case 'step_cancelled':
      return `scope ${text(d.scope_id)}`
    case 'build_pinned':
      return d.build_id ? `to build ${text(d.build_id)} (set ${text(d.build_set)})${d.previous_set ? `, was set ${text(d.previous_set)}` : ', was not pinned'}` : `unpinned${d.previous_set ? `, was set ${text(d.previous_set)}` : ''}`
    default:
      return ''
  }
}

// ---- archive ---------------------------------------------------------------------------------------------------------------

export function formatByteSize(bytes: number): string {
  if (bytes < 1024) return `${bytes} B`
  if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(bytes < 10 * 1024 ? 1 : 0)} KB`
  return `${(bytes / (1024 * 1024)).toFixed(bytes < 10 * 1024 * 1024 ? 1 : 0)} MB`
}

/** The size an oversized value was announced with (`{"$truncated": <bytes>}`), or null for anything else. */
export function truncatedSize(value: unknown): number | null {
  if (value === null || typeof value !== 'object' || Array.isArray(value)) return null
  const keys = Object.keys(value)
  const size = (value as Record<string, unknown>).$truncated
  return keys.length === 1 && typeof size === 'number' ? size : null
}

export const tooLarge = (bytes: number): string => `[too large to show: ${formatByteSize(bytes)}]`

/** The server cuts an oversized event's `data` as a whole (`data: {"$truncated": n}`): only that top-level marker is rewritten, never a value inside a payload. */
export function showTruncated(value: unknown): { value: unknown; any: boolean } {
  const size = truncatedSize(value)
  return size === null ? { value, any: false } : { value: tooLarge(size), any: true }
}

/** The words for a refused replay from the archive. */
export function archiveReplayFailure(error: unknown): { title: string; description: string } {
  if (error instanceof ApiError) {
    if (error.code === 'archive_redacted') return { title: 'This copy cannot be replayed', description: 'It was archived with its payloads removed (JOOBQUI_WORKFLOW_ARCHIVE_REDACT), and a replay needs them.' }
    if (error.code === 'history_too_large') return { title: 'The history is too large to replay', description: error.message }
    if (error.status === 404) return { title: 'Nothing to replay against', description: 'There is no archived copy, or the workflow is not registered on this server any more.' }
    if (error.status === 503) return { title: 'This archived run cannot be read', description: 'The file is damaged or unreadable. Trying again will not help.' }
    if (error.status === 429) return { title: 'Too busy', description: 'Two heavy calls are already running. Try again in a moment.' }
  }
  return { title: 'The replay could not run', description: error instanceof Error ? error.message : 'Unknown error' }
}

export const ARCHIVE_OFF_TEXT = 'The server keeps no archive of workflow histories. Set JOOBQUI_WORKFLOW_ARCHIVE_DIR (with JOOBQUI_WORKFLOW_RETENTION_DAYS) on the server to export runs before retention deletes them.'

/** A `404 not_found` on the archive routes means the archive is not configured here. */
export const archiveOff = (error: unknown): boolean => error instanceof ApiError && error.status === 404
