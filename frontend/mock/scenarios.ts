import type { StepView, WorkflowDetail } from '~/types/workflow'
import type { Prng } from '~/utils/prng'
import type { StepSpec } from './sim-engine'

export interface Scenario {
  name: string
  /** Builds the steps for one run; randomness decides which runs hit trouble. */
  /** `doom` forces a failure the run cannot recover from (used to seed realistic history). */
  build(prng: Prng, doom?: boolean): StepSpec[]
  queries: string[]
  /** Runs of this workflow are stopped, and end `timed_out`, once open this long. */
  timeout_ms?: number
  /** False keeps the workflow out of the random mix that seeds and tops up the world; it can still be started by name. */
  ambient?: boolean
}

const activity = (id: string, depends_on: string[], activityName: string, extra: Partial<StepSpec> = {}): StepSpec => ({
  id, kind: 'activity', depends_on, activity: activityName, duration_ms: [300, 2500], max_attempts: 3, backoff_ms: 800, fails: 0, ...extra,
})

/** The mock does not keep a run open while an activity is in flight, as the engine does: it closes once the undo is done. */
export const SCENARIOS: Scenario[] = [
  {
    name: 'order-fulfilment',
    queries: ['status', 'steps'],
    build: (p, doom) => {
      const doomed = doom || p.chance(0.15)
      return [
        activity('reserve_inventory', [], 'ReserveInventory', { compensate: 'ReleaseInventory' }),
        activity('charge_card', ['reserve_inventory'], 'ChargeCard', {
          compensate: 'RefundCard', fails: p.chance(0.4) ? p.int(1, 2) : 0, max_attempts: 4,
          error: { type: 'GatewayTimeout', message: 'payment gateway timed out' },
        }),
        { id: 'manager_approval', kind: 'signal', depends_on: ['charge_card'], signal: 'approve', duration_ms: [0, 0], max_attempts: 1, backoff_ms: 0, fails: 0 },
        activity('pack_items', ['manager_approval'], 'PackItems'),
        {
          id: 'ship', kind: 'child_workflow', depends_on: ['pack_items'], activity: 'shipment', duration_ms: [1500, 5000],
          max_attempts: 1, backoff_ms: 0, fails: doomed ? Infinity : 0,
        },
        activity('notify_customer', ['ship'], 'NotifyCustomer', { duration_ms: [150, 600] }),
      ]
    },
  },
  {
    name: 'etl-pipeline',
    queries: ['steps'],
    build: (p, doom) => [
      activity('extract_orders', [], 'ExtractOrders', { duration_ms: [800, 3000] }),
      activity('extract_users', [], 'ExtractUsers', { duration_ms: [600, 2500] }),
      activity('extract_events', [], 'ExtractEvents', { duration_ms: [1000, 4000], fails: p.chance(0.3) ? 1 : 0, error: { type: 'ConnectionError', message: 'source database unavailable' } }),
      activity('transform', ['extract_orders', 'extract_users', 'extract_events'], 'Transform', { duration_ms: [1500, 5000] }),
      activity('load_warehouse', ['transform'], 'LoadWarehouse', { duration_ms: [1000, 3500], compensate: 'TruncateStaging' }),
      activity('verify_counts', ['load_warehouse'], 'VerifyCounts', {
        duration_ms: [200, 800], fails: doom || p.chance(0.1) ? Infinity : 0, fatal: true,
        error: { type: 'IntegrityError', message: 'row counts do not match source' },
      }),
    ],
  },
  {
    name: 'ledger-close',
    queries: ['steps'],
    timeout_ms: 6000,
    ambient: false,
    build: () => [
      activity('open_books', [], 'OpenBooks', { duration_ms: [300, 600], compensate: 'ReopenBooks' }),
      activity('post_entries', ['open_books'], 'PostEntries', { duration_ms: [300, 600], compensate: 'ReversePostings' }),
      activity('reconcile_accounts', ['post_entries'], 'ReconcileAccounts', { duration_ms: [60_000, 60_000] }), // outlasts the timeout
    ],
  },
  {
    name: 'user-onboarding',
    queries: ['status'],
    build: () => [
      activity('create_account', [], 'CreateAccount', { duration_ms: [200, 900] }),
      activity('send_welcome_email', ['create_account'], 'SendWelcomeEmail', { duration_ms: [150, 700] }),
      { id: 'cool_down', kind: 'timer', depends_on: ['send_welcome_email'], duration_ms: [4000, 20_000], max_attempts: 1, backoff_ms: 0, fails: 0 },
      activity('send_tips_email', ['cool_down'], 'SendTipsEmail', { duration_ms: [150, 700] }),
    ],
  },
  {
    name: 'report-generation',
    queries: ['steps'],
    build: (p, doom) => [
      activity('gather_data', [], 'GatherData', { duration_ms: [1000, 4000] }),
      activity('render_pdf', ['gather_data'], 'RenderPdf', {
        duration_ms: [2000, 6000], fails: doom ? Infinity : p.chance(0.25) ? 2 : 0, max_attempts: 3,
        error: { type: 'RenderError', message: 'headless browser crashed' },
      }),
      activity('upload', ['render_pdf'], 'UploadToS3', { duration_ms: [400, 1500] }),
    ],
  },
]

/** The static shape of a run; statuses are filled in by folding its history. */
export function baseDetail(id: string, scenario: Scenario, specs: StepSpec[]): WorkflowDetail {
  const steps: StepView[] = specs.map((s) => ({
    id: s.id,
    kind: s.kind,
    status: 'pending',
    depends_on: s.depends_on,
    attempt: 0,
    activity: s.activity ?? null,
    signal: s.signal ?? null,
    child_id: null,
    input: null,
    output: null,
    error: null,
    started_at: null,
    closed_at: null,
    compensated: false,
    max_attempts: s.max_attempts,
  }))
  return {
    id, name: scenario.name, status: 'pending', started_at: 0, closed_at: null, def_hash: scenario.name.length.toString(16).padStart(2, '0') + 'ab12cd34ef56',
    seq: 0, parent_id: null, steps_total: steps.length, steps_done: 0, input: null, output: null, failure: null,
    cancel_requested: false, cancel_trigger: 'cancel', compensating: false, compensation_incomplete: false, steps, compensations: [], queries: scenario.queries,
  }
}
