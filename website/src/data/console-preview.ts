// Data for the JoobQUI console replica (#console). The frame copies the self-hosted console (frontend/): its sidebar,
// header, page titles, columns, badges and button labels (frontend/layouts/default.vue, components/layout/NavLinks.vue,
// pages/index.vue, pages/workflows/[id].vue, pages/dlq/index.vue, pages/audit.vue). Numbers are sample data (the frame
// says so); the shapes are the console's wire types (frontend/types/telemetry.ts, queue.ts, admin.ts, workflow.ts), so
// the replica never shows a screen, a column or an action the console does not have. Job and workflow names are the
// conformance workers' (examples/conformance/*): conf.dead, conf-saga-<lang>, conf-signal-<lang>.

export type Tone = 'accent' | 'ok' | 'warn' | 'pro' | 'err' | 'muted';

export interface ConsoleView {
  id: 'queues' | 'workflows' | 'dlq' | 'audit';
  label: string;
  /** Short label for narrow screens. */
  short: string;
  /** The console route the view copies (frontend/pages), as served under /ui/. */
  route: string;
  title: string;
  description: string;
  callouts: { title: string; body: string; tone: Tone }[];
}

/** The console's sidebar (frontend/components/layout/NavLinks.vue), in its order, for an admin. */
export const nav: { label: string; icon: string; section?: string; view?: ConsoleView['id']; badge?: boolean }[] = [
  { label: 'Overview', icon: 'LayoutDashboard', section: 'Operations', view: 'queues' },
  { label: 'Queues', icon: 'Layers' },
  { label: 'Jobs', icon: 'ListChecks' },
  { label: 'Dead letters', icon: 'TriangleAlert', view: 'dlq', badge: true },
  { label: 'Workers', icon: 'Cpu' },
  { label: 'Schedules', icon: 'CalendarClock' },
  { label: 'Alerts', icon: 'Bell' },
  { label: 'Workflows', icon: 'GitBranch', section: 'Workflows', view: 'workflows' },
  { label: 'Workflow schedules', icon: 'CalendarCheck' },
  { label: 'Worker builds', icon: 'Boxes' },
  { label: 'Workflow archive', icon: 'Archive' },
  { label: 'Access', icon: 'KeyRound', section: 'Instance' },
  { label: 'Audit', icon: 'ScrollText', view: 'audit' },
  { label: 'Security', icon: 'ShieldCheck' },
  { label: 'Settings', icon: 'Settings' },
  { label: 'Documentation', icon: 'BookOpen' },
];

export const consolePreview = {
  eyebrow: 'JoobQUI console',
  heading: 'The operator console your on-call team will actually open',
  intro:
    'JoobQUI runs next to your workers and reads the same Redis. The frame below copies the self-hosted console, page for page, with sample numbers: the re-drive, the signal and the audit log work.',
  sampleNote: 'Replica · sample data',
  host: 'queues.example.com',
  user: { role: 'admin' as const, teams: 2, workers: 5 },

  views: [
    {
      id: 'queues',
      label: 'Queues & throughput',
      short: 'Overview',
      route: '/ui/',
      title: 'Throughput and latency, as it happens',
      description:
        'The overview listens to a WebSocket stream of lifecycle events and metric ticks: throughput, p50 / p95 / p99 latency, every queue’s backlog and busy workers, from 1 minute to 7 days.',
      callouts: [
        { title: 'Live stream', body: 'The header says Live while the stream is open, and when it drops.', tone: 'ok' },
        { title: 'Latency percentiles', body: 'p50, p95 and p99 from the run-time histogram JoobQ keeps in Redis; per queue too, with a JoobQ Pro key.', tone: 'accent' },
        { title: 'Quick actions', body: 'Drain or resume every queue at once, operators and admins only; viewers see them disabled.', tone: 'warn' },
      ],
    },
    {
      id: 'workflows',
      label: 'Workflow & saga inspector',
      short: 'Workflows',
      route: '/ui/workflows/conf-signal-python-7d2e',
      title: 'Each run as a graph, with its full history',
      description:
        'With a JoobQ Pro key on the server: every step of a run, its compensations and its event history. Operators signal, cancel, terminate or re-drive a run, and every one of those calls is audited.',
      callouts: [
        { title: 'Saga compensation', body: 'A step that fails for good undoes the completed ones, newest first.', tone: 'warn' },
        { title: 'Signals with timeouts', body: '`wait_for` parks the run without holding a worker until the signal or the timeout.', tone: 'pro' },
        { title: 'Try it', body: 'Run the simulation: send the approve signal, or watch `release` compensate a failed charge.', tone: 'accent' },
      ],
    },
    {
      id: 'dlq',
      label: 'Dead letters & re-drive',
      short: 'Dead letters',
      route: '/ui/dlq',
      title: 'Dead letters, triaged in bulk',
      description:
        'Every dead letter with its error class and message; open one for its stack trace and the stored job, secret-looking values masked. Re-drive one, or select many and re-drive or purge them at once.',
      callouts: [
        { title: 'NonRetryableError', body: 'A job that raises it skips its remaining retries and goes straight to the dead letters.', tone: 'err' },
        { title: 'Outcome per job', body: 'The answer counts what was re-driven and what was skipped: already gone, or unreadable.', tone: 'ok' },
        { title: 'Try it', body: 'Re-drive the selected rows, or open a job and re-drive it: the Audit view gets the row.', tone: 'accent' },
      ],
    },
    {
      id: 'audit',
      label: 'Security & audit',
      short: 'Audit',
      route: '/ui/audit',
      title: 'Access control an auditor can read',
      description:
        'viewer, operator and admin enforced by the server on every route; OpenID Connect single sign-on, TOTP two-factor, admin-issued API tokens, and an audit row for every change and every sign-in.',
      callouts: [
        { title: 'Critical changes first', body: 'Token, role and second-factor changes write the audit row before they act.', tone: 'ok' },
        { title: 'Denied is recorded too', body: 'A viewer’s refused purge is a row, with the address it came from.', tone: 'warn' },
        { title: 'Export', body: 'CSV or JSON, filtered by actor, action, outcome and date.', tone: 'muted' },
      ],
    },
  ] satisfies ConsoleView[],

  /** Overview (pages/index.vue). KPI values follow TelemetryKpis; `delta` is the change since the page opened. */
  ranges: ['1m', '15m', '1h', '24h', '7d'],
  range: '15m',
  kpis: [
    { label: 'Active workflows', icon: 'GitBranch', value: '8', delta: '1', up: true, bad: false },
    { label: 'Jobs/s', icon: 'Zap', value: '103.9', delta: '15.6', up: true, bad: false, spark: [62, 70, 58, 74, 66, 80, 61, 72, 77, 64, 83, 69, 75, 60, 79, 71, 66, 84, 70, 76, 63, 81, 68, 74, 78, 65, 82, 72, 69, 88] },
    { label: 'Failed / DLQ', icon: 'TriangleAlert', value: '13', delta: '2', up: true, bad: true },
    { label: 'Worker nodes', icon: 'Cpu', value: '5' },
    { label: 'p99', icon: 'Timer', value: '280ms', delta: '31ms', up: false, bad: false, spark: [58, 66, 52, 71, 60, 49, 68, 74, 55, 63, 70, 51, 65, 77, 59, 62, 72, 54, 67, 61, 75, 57, 64, 69, 53, 70, 62, 58, 66, 60] },
  ] as { label: string; icon: string; value: string; delta?: string; up?: boolean; bad?: boolean; spark?: number[] }[],
  /** Jobs per second, one point every 10 s over the 15 minute window. */
  throughput: [
    142, 151, 138, 156, 147, 160, 133, 149, 158, 141, 153, 162, 137, 150, 145, 159, 136, 152, 148, 164, 139, 155, 146, 131, 157,
    144, 161, 140, 150, 154, 135, 149, 158, 143, 152, 147, 163, 138, 151, 156, 142, 129, 153, 148, 160, 137, 150, 145, 157, 141,
    154, 162, 136, 149, 152, 144, 159, 139, 151, 147, 104,
  ],
  latency: {
    p50: [22, 25, 21, 24, 23, 27, 22, 20, 26, 24, 23, 21, 25, 28, 22, 24, 23, 20, 26, 25, 22, 24, 27, 21, 23, 25, 22, 26, 24, 23],
    p95: [118, 131, 109, 140, 122, 115, 136, 127, 112, 144, 120, 129, 108, 138, 125, 117, 133, 121, 142, 113, 130, 124, 111, 137, 126, 119, 134, 116, 128, 141],
    p99: [305, 342, 288, 371, 318, 296, 352, 330, 279, 384, 311, 336, 290, 362, 324, 301, 347, 315, 376, 284, 339, 322, 298, 358, 327, 309, 344, 292, 333, 280],
  },
  /** Ticks under the charts: the last 15 minutes. */
  times: ['5:15 p.m.', '5:18 p.m.', '5:21 p.m.', '5:24 p.m.', '5:27 p.m.'],
  queues: [
    { name: 'default', teams: ['payments'], services: ['checkout-api'], size: 22, processing: 5, concurrency: 8 },
    { name: 'emails', teams: ['growth'], services: ['notifier'], size: 33, processing: 6, concurrency: 10 },
    { name: 'billing', teams: ['payments'], services: ['billing-worker'], size: 2, processing: 4, concurrency: 8 },
    { name: 'conf-python', teams: [], services: ['conformance-python'], size: 0, processing: 1, concurrency: 4 },
    { name: 'reports', teams: ['growth'], services: ['notifier'], size: 31, processing: 0, concurrency: 8, paused: true },
    { name: 'webhooks', teams: ['payments'], services: ['checkout-api'], size: 5, processing: 6, concurrency: 12 },
  ] as { name: string; teams: string[]; services: string[]; size: number; processing: number; concurrency: number; paused?: boolean }[],

  /** Run detail (pages/workflows/[id].vue): the simulator's two conformance runs (src/data/workflow-sim.ts). */
  run: { definition: '4f9c2a71d0be', started: '2026-11-08 13:42:47', duration: '6.2s' },

  /** Dead letters (pages/dlq/index.vue): DlqEntry rows. `class` is the exception class traceOf() finds in the stored job. */
  deadLetters: [
    {
      jid: '4e1c9a07-5b2d-4f8e-9c11-2a7d3e0f6b19',
      queue: 'conf-python',
      failed: '2m ago',
      class: 'NonRetryableError',
      error: 'permanent failure p-51c2',
      language: 'python',
      selected: true,
      job: 'conf.dead',
      args: '{ "probe": "p-51c2" }',
      frames: [
        { n: 1, fn: 'invoke', file: 'joobq/__init__.py:1501', origin: 'library' },
        { n: 2, fn: 'dead_job', file: 'worker.py:70', origin: 'app' },
      ],
    },
    {
      jid: '9f2ca41e-77d0-4c3b-8a52-c1e09b6d2f34',
      queue: 'emails',
      failed: '7h 10m ago',
      class: 'Mailer::SmtpError',
      error: '421 4.7.0 try again later',
      language: 'crystal',
      selected: true,
      job: 'WelcomeEmailJob',
      args: '{ "user_id": 48213, "token": "[masked]" }',
      frames: [
        { n: 1, fn: 'deliver', file: 'lib/mailer/src/smtp.cr:88:7', origin: 'library' },
        { n: 2, fn: 'perform', file: 'src/jobs/welcome_email_job.cr:19:5', origin: 'app' },
      ],
    },
    {
      jid: 'c81a77f2-0e4b-4d61-b9a3-5f2e8c107d4a',
      queue: 'emails',
      failed: '7h 49m ago',
      class: 'Mailer::SmtpError',
      error: '421 4.7.0 try again later',
      language: 'crystal',
      selected: true,
      job: 'WelcomeEmailJob',
      args: '{ "user_id": 48177, "token": "[masked]" }',
      frames: [
        { n: 1, fn: 'deliver', file: 'lib/mailer/src/smtp.cr:88:7', origin: 'library' },
        { n: 2, fn: 'perform', file: 'src/jobs/welcome_email_job.cr:19:5', origin: 'app' },
      ],
    },
    {
      jid: '6c3cdad9-b628-4be2-9ab5-40635eb87e73',
      queue: 'billing',
      failed: '9h 41m ago',
      class: 'PG::ConnectionLost',
      error: 'connection reset by peer',
      language: 'crystal',
      selected: false,
      job: 'ChargeJob',
      args: '{ "invoice": "inv_20931", "card_number": "[encrypted]" }',
      frames: [
        { n: 1, fn: 'post_entry', file: 'src/repositories/ledger_repository.cr:31:5', origin: 'app' },
        { n: 2, fn: 'perform', file: 'src/jobs/charge_job.cr:27:9', origin: 'app' },
      ],
    },
    {
      jid: '61f0c919-e3d2-47a8-8c05-93b4e2a1f6d0',
      queue: 'billing',
      failed: '13h 33m ago',
      class: null,
      error: 'Job could not be parsed',
      language: null,
      selected: false,
      unreadable: true,
      job: null,
      args: null,
      frames: [],
    },
    {
      jid: 'ec308a7c-1d64-4f2b-a9e8-7b5c0d3e91f2',
      queue: 'webhooks',
      failed: '20h 39m ago',
      class: 'Redis::CommandTimeoutError',
      error: 'Redis command timed out after 2.0s',
      language: 'crystal',
      selected: false,
      job: 'DeliverWebhookJob',
      args: '{ "endpoint": "[masked]", "event": "invoice.paid" }',
      frames: [
        { n: 1, fn: 'command', file: 'lib/redis/src/redis/connection.cr:142:11', origin: 'library' },
        { n: 2, fn: 'perform', file: 'src/jobs/deliver_webhook_job.cr:33:7', origin: 'app' },
      ],
    },
  ] as {
    jid: string;
    queue: string;
    failed: string;
    class: string | null;
    error: string;
    language: string | null;
    selected: boolean;
    unreadable?: boolean;
    job: string | null;
    args: string | null;
    frames: { n: number; fn: string; file: string; origin: 'app' | 'library' }[];
  }[],
  /** The sidebar's dead-letter count (queue totals; the page lists the most recent). */
  deadTotal: 6,

  /** Audit (pages/audit.vue): AuditEvent rows, newest first; `ago` is seconds before the page opened. A call that names
   * no action is recorded as `METHOD /path` with the path as its target (src/handlers/api/audit_recorder.cr). */
  audit: [
    { ago: 140, actor: 'ada@example.com', role: 'admin', action: 'dlq.redrive', target: 'dlq', detail: '1 jid', outcome: 'success', client: '10.0.0.4' },
    { ago: 1180, actor: 'lin@example.com', role: 'operator', action: 'POST /workflows/conf-signal-go-55aa/signal', target: '/workflows/conf-signal-go-55aa/signal', outcome: 'success', client: '10.0.0.7' },
    { ago: 2650, actor: 'ada@example.com', role: 'admin', action: 'token.create', target: 'prometheus-scrape', detail: 'viewer, no expiry', outcome: 'success', client: '10.0.0.4' },
    { ago: 4320, actor: 'sam@example.com', role: 'viewer', action: 'POST /dlq/purge', target: '/dlq/purge', outcome: 'denied', client: '10.0.0.9' },
    { ago: 5470, actor: 'lin@example.com', role: 'operator', action: 'mfa.enable', target: 'lin@example.com', outcome: 'success', client: '10.0.0.7' },
    { ago: 7760, actor: 'mallory', role: '', action: 'session.sign_in', target: 'mallory', outcome: 'failure', client: '203.0.113.5' },
  ] as { ago: number; actor: string; role: '' | 'viewer' | 'operator' | 'admin'; action: string; target: string; detail?: string; outcome: 'success' | 'failure' | 'denied'; client: string }[],
};
