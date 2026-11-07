// The edition comparison table. A cell is `true` (included), `false` (not included) or a short
// string (included, with a qualifier). Add a row by appending to a group's `rows`.

export type Cell = boolean | string;

export interface ComparisonRow {
  feature: string;
  oss: Cell;
  pro: Cell;
  console: Cell;
}

export interface ComparisonGroup {
  group: string;
  rows: ComparisonRow[];
}

export interface ComparisonColumn {
  key: 'oss' | 'pro' | 'console';
  name: string;
  sub: string;
}

export const comparisonHeading = {
  eyebrow: 'Comparison',
  title: 'What each part of the ecosystem gives you',
  intro: 'JoobQ Pro builds on the open-source core; JoobQUI operates both and runs the SDK gateway. The JoobQUI column says what the self-hosted server and its console add; a feature marked Pro there needs a JoobQ Pro key on the server.',
};

export const comparisonColumns: ComparisonColumn[] = [
  { key: 'oss', name: 'JoobQ', sub: 'Open source (MIT)' },
  { key: 'pro', name: 'JoobQ Pro', sub: 'Commercial shard, licence key' },
  { key: 'console', name: 'JoobQUI', sub: 'Self-hosted, licensed' },
];

export const comparison: ComparisonGroup[] = [
  {
    group: 'Queues and jobs',
    rows: [
      { feature: 'Typed jobs, Redis queues, per-queue workers', oss: true, pro: true, console: 'Pause, resume, clear, resize' },
      // joobqui sdks/ + src/endpoints/api/sdk_endpoints.cr (the gateway the 8 SDKs call).
      { feature: 'Worker languages', oss: 'Crystal', pro: 'Crystal', console: '+ 8 SDKs via /api/v1/sdk' },
      { feature: 'Retries with exponential backoff', oss: true, pro: true, console: 'Retry and delete jobs' },
      { feature: 'Dead-letter set and redrive', oss: true, pro: true, console: 'Bulk redrive and purge' },
      { feature: 'Delayed, recurring and cron jobs', oss: true, pro: true, console: 'Pause, resume, run now' },
      // joobqui sdk_gateway.cr (claim_tasks, queue_throttle): only queues defined in the server's own JoobQ config.
      { feature: 'Queue throttling (per queue, at claim)', oss: true, pro: true, console: 'SDK queues the server’s JoobQ config defines' },
      { feature: 'Encrypted job properties (AES-256-GCM)', oss: true, pro: true, console: 'Shown as [encrypted]' },
      // joobq ships no OpenAPI file (docs/openapi.yaml does not exist); its management API is off by default and
      // needs the JOOBQ_API_*_TOKEN bearer tokens. JoobQUI serves Azu::OpenAPI.document at /api/v1/openapi.json.
      { feature: 'HTTP management API', oss: 'Bearer tokens, no OpenAPI file', pro: 'Same as JoobQ', console: 'OpenAPI 3.1, /api/v1' },
      // joobq src/joobq/middlewares/timeout.cr: a job past `expires` is dead-lettered before it runs.
      { feature: 'Job expiry', oss: true, pro: true, console: false },
      // joobqui sdk_gateway.cr: POST /sdk/jobs/batch (Core, 1 to 500 jobs), unique `while_locked` Core, the two release
      // modes and POST /sdk/rate-limit answer 402 pro_required without a Pro key. joobq-pro: Batch (callbacks), UniqueJobs,
      // RateLimiter, Timeout.
      { feature: 'Batch enqueue', oss: false, pro: false, console: 'SDK `enqueue_many`, 1 to 500 jobs' },
      { feature: 'Batches with completion callbacks', oss: false, pro: 'Crystal only', console: false },
      { feature: 'Unique jobs', oss: false, pro: true, console: 'SDKs: `while_locked`; the release modes need Pro' },
      { feature: 'Rate limiting (per key, across processes)', oss: false, pro: true, console: 'SDK `rate_limit`, needs Pro' },
      { feature: 'Run timeouts', oss: false, pro: true, console: false },
    ],
  },
  {
    group: 'Durable workflows',
    rows: [
      { feature: 'Event-sourced history in Redis', oss: false, pro: true, console: 'Event history, time travel' },
      // joobqui: the gateway compiles SDK blueprints into engine definitions (templates/sdks/CONTRACT.md "Workflows").
      { feature: 'Workflows written with the 8 SDKs', oss: false, pro: 'The engine conducts them', console: 'Gateway, needs Pro' },
      { feature: 'Sagas: compensation newest first', oss: false, pro: true, console: 'Cancel with compensation' },
      { feature: 'Signals, queries, timers, child workflows', oss: false, pro: true, console: 'Signal, query' },
      { feature: 'Validated updates', oss: false, pro: 'Crystal; SDKs coming', console: 'Send updates' },
      { feature: 'Deterministic replay and migration', oss: false, pro: true, console: 'Replay, migrate (dry run)' },
      { feature: 'Continue-as-new', oss: false, pro: true, console: 'Continue a run now' },
      { feature: 'Cancellation scopes', oss: false, pro: 'Crystal; SDKs coming', console: 'Cancel one scope' },
      { feature: 'Worker build ids', oss: false, pro: 'Crystal workers', console: 'Promote, retire, re-pin' },
      { feature: 'Search attributes and workflow schedules', oss: false, pro: true, console: 'Filter runs, manage schedules' },
      { feature: 'Bulk operations with dry run', oss: false, pro: false, console: 'Up to 200 ids or a filter, needs Pro' },
    ],
  },
  {
    group: 'Operations and security',
    rows: [
      // joobq src/joobq/latency.cr records the run-time histogram (joobq:stats:latency); JoobQUI's
      // src/services/api/latency_sampler.cr reads it for the charts.
      { feature: 'Latency percentiles (p50 / p95 / p99)', oss: 'Histogram in Redis', pro: true, console: 'Live charts, 1 min to 7 days' },
      // joobqui server.cr: no alert manager (and no /alerts* routes) without a Pro key; channels exist either way.
      { feature: 'Alert rules', oss: false, pro: true, console: 'Rules, acknowledgement, needs Pro' },
      { feature: 'Email, Slack, PagerDuty and signed webhook channels', oss: false, pro: false, console: 'They deliver Pro alerts' },
      { feature: 'Prometheus metrics endpoint', oss: false, pro: false, console: '/metrics' },
      { feature: 'Roles, API tokens and audit log', oss: false, pro: false, console: 'viewer · operator · admin' },
      { feature: 'TOTP two-factor and OIDC single sign-on', oss: false, pro: false, console: 'SSO from the Team tier' },
      { feature: 'Secret-looking payload keys masked', oss: false, pro: 'History archive redaction', console: 'Every view and export' },
    ],
  },
];
