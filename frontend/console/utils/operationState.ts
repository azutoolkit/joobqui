import type { OperationRow, OperationsPage } from '../types/operations'
export const operationIdentity = (row: OperationRow) => JSON.stringify([row.id, row.position ?? null, row.revision ?? null])
export interface OperationIntent { kind: 'pause' | 'resume' | 'redrive'; row: OperationRow; generation: number; key?: string }
export function optimisticOperation(page: OperationsPage, intent: OperationIntent): OperationsPage {
  const found = page.items.some(row => operationIdentity(row) === operationIdentity(intent.row))
  if (!found) return page
  const items = intent.kind === 'redrive' ? page.items.filter(row => operationIdentity(row) !== operationIdentity(intent.row)) : page.items.map(row => row.id === intent.row.id ? { ...row, status: intent.kind === 'pause' ? 'paused' : 'active' } : row)
  return { ...page, items, total: intent.kind === 'redrive' ? Math.max(0, page.total - 1) : page.total }
}
const definite = new Set(['forbidden_role', 'admin_required', 'unauthenticated', 'environment_not_found', 'invalid_idempotency_key', 'invalid_redrive_request', 'invalid_control_request', 'idempotency_conflict', 'record_changed', 'job_not_redrivable', 'resource_not_found', 'schedule_controls_unpublished', 'rate_limited', 'request_too_large', 'invalid_json'])
export function operationIsUnconfirmed(error: unknown) { return !definite.has(error instanceof Error ? error.message : '') }
