import type { OperationResource, OperationsPage, OperationRow } from '../types/operations'
export function operationFixture(resource: OperationResource, environment: string): OperationsPage {
  const rows: Record<OperationResource, OperationRow[]> = {
    queues: [{ id: 'critical', name: 'critical', status: 'active', waiting: 24, processing: 8, processed: 1284902 }, { id: 'mailers', name: 'mailers', status: 'active', waiting: 148, processing: 16, processed: 2418032 }, { id: 'exports', name: 'exports', status: 'paused', waiting: 3, processing: 0, processed: 18420 }],
    jobs: Array.from({ length: 8 }, (_, i) => ({ id: `018f39d2-12ae-7000-8000-${String(910004820120 + i)}`, queue: 'mailers', status: 'waiting', retries: 3, payload: { job_type: 'WelcomeEmail', customer_id: `cus_${10042 + i}`, template: 'welcome', environment, metadata: { locale: 'en-US' } } })),
    dlq: [{ id: '018f39d2-12ae-7000-8000-910004810301', queue: 'critical', status: 'dead', retries: 0, payload: { invoice_id: 'inv_1042', error: 'Payment provider timeout', attempts: 4 } }],
    workers: [{ id: 'worker-us-east-01', host: 'ip-10-0-4-21', status: 'running', concurrency: 16, fibers_active: 8, queues: ['critical', 'mailers'] }, { id: 'worker-us-east-02', host: 'ip-10-0-4-22', status: 'running', concurrency: 16, fibers_active: 6, queues: ['exports'] }],
    schedules: [{ id: 'billing-daily-42', name: 'Daily billing', expression: '0 2 * * *', timezone: 'UTC', queue: 'critical', status: 'active' }],
    'workflow-builds': [{ id: 'release-2026.10', builds: ['2026.10.1', '2026.10.2'], workers: 4, pinned: 12, backlog: 3, status: 'registered' }],
    'workflow-archive': [{ id: 'archived-order-042', name: 'Order fulfilment', status: 'completed', events: 24, archived_at: 1793400000000, redacted: true }],
    'workflow-schedules': [{ id: 'nightly-reconciliation', name: 'Reconciliation', expression: '0 2 * * *', timezone: 'America/New_York', status: 'active' }],
    workflows: [{ id: 'order-fulfilment-042', name: 'Order fulfilment', status: 'running', seq: '18' }],
  }
  return { items: rows[resource], total: rows[resource].length, next_offset: null, skipped: 0, queue: 'mailers', queues: ['critical', 'mailers', 'exports'], observed_at: '2026-10-31T12:00:00Z', catalog_status: 'published', schedule_controls: true }
}
