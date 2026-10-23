import { ApiError } from '~/types/api'
import type { DivergenceKind, ReplayResult, RunInfo, UpdateOutcome } from '~/types/workflowFeatures'
import type { UpdateStatus, WorkflowDetail } from '~/types/workflow'

export const UPDATE_ID = /^[A-Za-z0-9_-]{1,64}$/
export const MIN_UPDATE_WAIT_MS = 100
export const MAX_UPDATE_WAIT_MS = 30_000
export const DEFAULT_UPDATE_WAIT_MS = 10_000

/** A fresh update id (the call is idempotent per id, so a retry of the same form must reuse it, and a new attempt takes a new one). */
export function newUpdateId(random: () => number = Math.random): string {
  const alphabet = 'abcdefghijklmnopqrstuvwxyz0123456789'
  let id = 'upd-'
  for (let i = 0; i < 12; i++) id += alphabet[Math.floor(random() * alphabet.length)]
  return id
}

export const validateUpdateId = (id: string): string | null => (UPDATE_ID.test(id) ? null : 'Use 1 to 64 letters, digits, "_" or "-".')

export const validateUpdateWait = (ms: number): string | null =>
  Number.isInteger(ms) && ms >= MIN_UPDATE_WAIT_MS && ms <= MAX_UPDATE_WAIT_MS ? null : `Wait between ${MIN_UPDATE_WAIT_MS} and ${MAX_UPDATE_WAIT_MS} ms.`

const REJECTION: Record<string, string> = {
  validation_failed: 'The workflow’s validator said no.',
  unknown_update: 'This workflow does not define an update with that name.',
  workflow_closed: 'The run had already finished.',
  workflow_unwinding: 'The run is cancelling or compensating and takes no more updates.',
  unknown_validator: 'The definition names a validator this server did not register.',
}

/** Why an update was rejected, in words (the handler’s own `message` goes next to it). */
export const rejectionText = (reason: string | null): string => (reason ? (REJECTION[reason] ?? `Rejected (${reason}).`) : 'Rejected.')

export const UPDATE_TONE: Record<UpdateStatus, 'success' | 'warning' | 'danger' | 'active'> = {
  completed: 'success', rejected: 'warning', failed: 'danger', accepted: 'active',
}

/** `accepted` means the wait ran out: the update is recorded and still running, so the outcome is asked for again. */
export const isPending = (o: Pick<UpdateOutcome, 'status'>): boolean => o.status === 'accepted'

/** Next wait before asking again about an accepted update: 1 s, then 2 s, then 3 s and so on up to `cap`. */
export const pollDelay = (attempt: number, cap = 5000): number => Math.min(1000 * (attempt + 1), cap)

export const DIVERGENCE_LABEL: Record<DivergenceKind, string> = {
  mismatch: 'The code decided differently from the recording',
  unexpected: 'The code did something the history never recorded',
  unknown_step: 'A recorded step no longer exists in the definition',
  unsupported_version: 'A recorded version is no longer supported',
  definition_mismatch: 'The definition changed',
  invalid_event: 'The history holds an event that cannot be read',
}

/** One sentence for the verdict of a replay. */
export function replayVerdict(r: ReplayResult): string {
  if (r.ok) return `Replayed ${r.events} ${r.events === 1 ? 'event' : 'events'} against the registered definition without a difference.`
  const d = r.divergence
  return d ? `Diverged at event ${d.seq} (position ${d.index}): ${DIVERGENCE_LABEL[d.kind]}.` : 'The replay did not match the recording.'
}

/** Whether a migration was refused because the new code would decide differently (only an admin may then force it). */
export const migrationDiverged = (r: { migrated: boolean; replay: ReplayResult }): boolean => !r.migrated && !r.replay.ok

/** "Run 2 of 3". */
export function runPosition(run: number | undefined, chain: RunInfo[]): string | null {
  if (!run || chain.length === 0) return null
  return `Run ${run} of ${Math.max(chain.length, ...chain.map((r) => r.run))}`
}

export const previousRun = (chain: RunInfo[], id: string): RunInfo | undefined => {
  const i = chain.findIndex((r) => r.id === id)
  return i > 0 ? chain[i - 1] : undefined
}

export const nextRun = (chain: RunInfo[], id: string): RunInfo | undefined => {
  const i = chain.findIndex((r) => r.id === id)
  return i >= 0 ? chain[i + 1] : undefined
}

/** The server words it `Workflow continued as a new run (<id>); act on that one`. */
const NAMED_RUN = /continued as a new run \(([^()\s]+)\)/
const RUN_ID = /[\w.:-]+--r\d+/

/**
 * The successor of a run that continued as new, for the 409 that terminate, cancel and re-drive answer on it. The server names
 * it in the error (in `details` or in the message); failing that the detail already knows it.
 */
export function successorOf(error: unknown, detail?: Pick<WorkflowDetail, 'continued_to'> | null): string | null {
  if (error instanceof ApiError && error.status === 409) {
    const d = error.details as { successor?: unknown; continued_to?: unknown; run_id?: unknown } | null | undefined
    for (const v of [d?.successor, d?.continued_to, d?.run_id]) if (typeof v === 'string' && v) return v
    const found = NAMED_RUN.exec(error.message)?.[1] ?? RUN_ID.exec(error.message)?.[0]
    if (found) return found
  }
  return detail?.continued_to ?? null
}

/** Terminate, cancel and re-drive answer 409 on a run that moved on; its message is no help to a person without the link. */
export const isConflict = (error: unknown): boolean => error instanceof ApiError && (error.status === 409 || error.code === 'conflict')

export const CONTINUED_EXPLANATION = 'This run closed by continuing as a new run, so it cannot be terminated, cancelled or re-driven. Act on the run that took over.'

/** Words for what a 409 from continue-as-new means (finished, a child, or activities still running). */
export const CONTINUE_REFUSED = 'The run cannot continue as new right now: it has finished, is a child of another workflow, or still has activities running (wait for them or cancel).'
