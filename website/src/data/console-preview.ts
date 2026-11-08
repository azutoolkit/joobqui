// Data for the JoobQUI console preview (#console). Numbers are illustrative sample data (the page labels the frame
// "Mock-up with sample data"); names, statuses, event types, audit actions, roles and routes are the real ones from
// joobqui (frontend/pages/*.vue, frontend/types/*.ts, src/services/api/**) and joobq-pro, so the mock never shows a
// screen or an action the console does not have. Job and workflow names are the conformance workers'
// (examples/conformance/*): conf.retry, conf.dead, conf-saga-<lang>, conf-signal-<lang>.

export type Tone = 'accent' | 'ok' | 'warn' | 'pro' | 'err' | 'muted';

export interface ConsoleView {
  id: 'queues' | 'workflows' | 'dlq' | 'audit';
  label: string;
  /** Short label for narrow screens. */
  short: string;
  /** The console route the view imitates (frontend/pages). */
  route: string;
  title: string;
  description: string;
  callouts: { title: string; body: string; tone: Tone }[];
}

export const consolePreview = {
  eyebrow: 'JoobQUI console',
  heading: 'The operator console your on-call team will actually open',
  intro:
    'JoobQUI runs next to your workers and reads the same Redis. The frame below is an interactive mock-up with sample numbers; every view, action, status and role in it is the console’s own.',
  sampleNote: 'Mock-up · sample data',
  host: 'queues.example.com',

  views: [
    {
      id: 'queues',
      label: 'Queues & throughput',
      short: 'Queues',
      route: '/ui/',
      title: 'Throughput and latency, as it happens',
      description:
        'The overview listens to a WebSocket stream of lifecycle events and metric ticks: throughput, queue depth and p50 / p95 / p99 latency for all queues or one, with Crystal and SDK workers side by side.',
      callouts: [
        { title: 'Live stream', body: 'Windows from 1 minute to 7 days; the page says when the stream drops.', tone: 'ok' },
        { title: 'Latency percentiles', body: 'p95 and p99 from the run-time histogram JoobQ keeps in Redis; the charts, per queue too, need a JoobQ Pro key.', tone: 'accent' },
        { title: 'Sealed fields stay sealed', body: '`encrypted_property` values show as `[encrypted]`: the console holds no key to open them.', tone: 'warn' },
      ],
    },
    {
      id: 'workflows',
      label: 'Workflow & saga inspector',
      short: 'Workflows',
      route: '/ui/workflows',
      title: 'Each run as a graph, with its full history',
      description:
        'With a JoobQ Pro key on the server: every step of a run, its compensations and its event history. Operators signal, cancel, terminate, retry a failed step or re-drive a run, and every one of those calls is audited.',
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
        'Every dead letter with its error, attempts, masked payload and stack trace. Re-drive one, or select many and re-drive or purge them at once; the answer reports each job’s outcome.',
      callouts: [
        { title: 'NonRetryableError', body: 'A job that raises it skips its remaining retries and goes straight to the dead letters.', tone: 'err' },
        { title: 'Outcome per job', body: 'succeeded, missing or unredrivable, never a silent partial success.', tone: 'ok' },
        { title: 'Export', body: 'CSV or JSON, up to 10,000 dead letters, secret-looking keys masked.', tone: 'muted' },
      ],
    },
    {
      id: 'audit',
      label: 'Security & audit',
      short: 'Audit',
      route: '/ui/audit',
      title: 'Access control an auditor can read',
      description:
        'viewer, operator and admin enforced by the server on every route; OpenID Connect single sign-on, TOTP two-factor, admin-issued API tokens, and an audit row for every state change.',
      callouts: [
        { title: 'Critical changes first', body: 'Token, role and second-factor changes write the audit row before they act.', tone: 'ok' },
        { title: 'SSO groups → roles', body: 'Provider groups map to roles; an admin can lock a role by hand.', tone: 'pro' },
        { title: 'Export', body: 'The audit log exports to CSV or JSON, filtered by actor, action and date.', tone: 'muted' },
      ],
    },
  ] satisfies ConsoleView[],

  kpis: [
    { label: 'Throughput', value: '1,284', unit: 'jobs/s', delta: '+6.2%', tone: 'accent' },
    { label: 'p95', value: '11.8', unit: 'ms', tone: 'ok' },
    { label: 'p99', value: '27.4', unit: 'ms', tone: 'warn' },
    { label: 'Workers', value: '42', unit: 'online', tone: 'pro' },
  ] as { label: string; value: string; unit: string; delta?: string; tone: Tone }[],
  /** 0..100 heights for the all-queues throughput chart. */
  series: [38, 42, 40, 47, 52, 49, 55, 61, 58, 64, 60, 66, 71, 68, 74, 70, 77, 73, 79, 82, 78, 84, 80, 86, 83, 88],
  queues: [
    { name: 'payments-sealed', sealed: true, depth: 128, rate: '412', p95: '9.6', p99: '21.0', workers: ['Crystal', 'Go'], state: 'running', spark: [30, 42, 38, 55, 50, 62, 58, 70, 66, 74, 71, 80] },
    { name: 'default', sealed: false, depth: 36, rate: '688', p95: '7.2', p99: '18.3', workers: ['Python', 'TypeScript'], state: 'running', spark: [50, 48, 56, 52, 60, 58, 54, 63, 61, 66, 64, 69] },
    { name: 'critical', sealed: false, depth: 2, rate: '184', p95: '4.1', p99: '9.8', workers: ['Crystal'], state: 'running', spark: [20, 24, 22, 30, 26, 34, 31, 28, 36, 33, 38, 35] },
    { name: 'reports', sealed: false, depth: 940, rate: '0', p95: '-', p99: '-', workers: ['Python'], state: 'paused', spark: [44, 40, 36, 30, 22, 14, 8, 4, 2, 0, 0, 0] },
  ],
  sealedJob: {
    queue: 'payments-sealed',
    job: 'Conf::SealedJob',
    fields: [
      { key: 'probe', value: '"p-7f3a"' },
      { key: 'card_number', value: '[encrypted]', sealed: true },
      { key: 'enqueued_before_ms', value: '1793452806112' },
    ],
  },

  runs: [
    { id: 'conf-signal-python-7d2e', status: 'running', note: 'waiting · approval' },
    { id: 'conf-saga-python-91b4', status: 'failed', note: 'compensated · release' },
    { id: 'conf-saga-go-2c18', status: 'completed', note: '2 steps' },
  ],

  deadLetters: [
    { jid: '4e1c…9a07', job: 'conf.dead', queue: 'conf-python', error: 'NonRetryableError', attempts: 1, selected: true },
    { jid: '9f2c…a41e', job: 'WelcomeEmailJob', queue: 'emails', error: 'SMTP gateway timeout', attempts: 4, selected: true },
    { jid: '3b7d…0c19', job: 'ChargeJob', queue: 'billing', error: 'decryption_error', attempts: 1, selected: false },
    { jid: 'c81a…77f2', job: 'WelcomeEmailJob', queue: 'emails', error: 'SMTP gateway timeout', attempts: 4, selected: true },
  ],
  retrying: { job: 'conf.retry', queue: 'conf-python', attempt: 2, of: 3, error: 'RuntimeError: transient failure on attempt 2' },
  inspector: {
    jid: '4e1c…9a07',
    job: 'conf.dead',
    error: 'NonRetryableError',
    message: 'permanent failure p-51c2',
    payload: '{ "probe": "p-51c2" }',
    trace: [
      'Traceback (most recent call last):',
      '  File "joobq/__init__.py", line 1501, in invoke',
      '    return handler(task.payload, ctx)',
      '  File "worker.py", line 70, in dead_job',
      '    raise NonRetryableError(f"permanent failure {payload[\'probe\']}")',
      'joobq.NonRetryableError: permanent failure p-51c2',
    ],
  },
  bulkResult: { succeeded: 3, missing: 0, unredrivable: 0 },

  members: [
    { name: 'ada@example.com', role: 'admin', mfa: true, sso: true },
    { name: 'lin@example.com', role: 'operator', mfa: true, sso: true },
    { name: 'sam@example.com', role: 'viewer', mfa: false, sso: false },
  ],
  /** Audit rows as the audit recorder writes them: a named action, or `METHOD /path` for a call that names none. */
  audit: [
    { time: '14:02:11', action: 'dlq.redrive', target: 'dlq · 1 jid', actor: 'ada@example.com', role: 'admin', outcome: 'success' },
    { time: '13:58:40', action: 'POST /workflows/conf-signal-go-55aa/signal', target: '/workflows/conf-signal-go-55aa/signal', actor: 'lin@example.com', role: 'operator', outcome: 'success' },
    { time: '13:41:03', action: 'token.create', target: 'prometheus-scrape · viewer, no expiry', actor: 'ada@example.com', role: 'admin', outcome: 'success' },
    { time: '13:12:27', action: 'mfa.enable', target: 'lin@example.com', actor: 'lin@example.com', role: 'operator', outcome: 'success' },
    { time: '12:59:04', action: 'session.sign_in', target: 'sam@example.com', actor: 'sam@example.com', role: 'viewer', outcome: 'success' },
  ] as { time: string; action: string; target: string; actor: string; role: 'viewer' | 'operator' | 'admin'; outcome: 'success' | 'failure' | 'denied' }[],
  security: [
    { label: 'Single sign-on', value: 'OpenID Connect · PKCE S256' },
    { label: 'Two-factor', value: 'TOTP · 10 recovery codes' },
    { label: 'Session', value: '60 min · revoked server-side' },
  ],
};
