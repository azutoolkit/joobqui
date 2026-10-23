import type { BulkWorkflowAction, BulkWorkflowResult } from '~/types/workflow'
import { MAX_BULK_IDS } from '~/types/workflow'

export const BULK_ACTIONS: { action: BulkWorkflowAction; label: string; verb: string }[] = [
  { action: 'terminate', label: 'Terminate', verb: 'terminate' },
  { action: 'cancel', label: 'Cancel', verb: 'cancel' },
  { action: 'signal', label: 'Signal', verb: 'signal' },
  { action: 'redrive', label: 'Redrive', verb: 're-drive' },
]

/** Adds or removes an id; adding stops at the server's cap, so the selection can always be sent. */
export function toggleSelected(selected: ReadonlySet<string>, id: string, max = MAX_BULK_IDS): Set<string> {
  const next = new Set(selected)
  if (next.has(id)) next.delete(id)
  else if (next.size < max) next.add(id)
  return next
}

/** One line saying what a finished call did, naming only what is not zero. */
export function summarizeBulk(result: BulkWorkflowResult): string {
  const parts = [`${result.succeeded} done`]
  if (result.missing.length) parts.push(`${result.missing.length} missing`)
  if (result.conflicted.length) parts.push(`${result.conflicted.length} not applicable`)
  if (result.failed.length) parts.push(`${result.failed.length} failed`)
  if (result.unattempted.length) parts.push(`${result.unattempted.length} not attempted (time ran out)`)
  return parts.join(', ')
}

/** The question the confirm dialog asks, from the dry run. */
export function confirmText(action: BulkWorkflowAction, preview: BulkWorkflowResult | null): string {
  const verb = BULK_ACTIONS.find((a) => a.action === action)?.verb ?? action
  if (!preview) return `Checking which workflows would be affected…`
  const n = preview.matched
  const missing = preview.missing.length ? ` (${preview.missing.length} no longer exist)` : ''
  return `${verb[0]!.toUpperCase()}${verb.slice(1)} ${n} workflow${n === 1 ? '' : 's'}?${missing}`
}
