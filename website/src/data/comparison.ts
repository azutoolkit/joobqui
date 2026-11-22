import { retry } from './retry';
import { languageCount, jobsOnlySdks } from './languages';

// The edition comparison table. A cell is `true` (included), `false` (not included), a short string (included, with a
// qualifier) or `{ text, partial?, note? }`: `partial` draws the amber "partial" badge, `note` points at a footnote of
// `comparisonNotes` (1-based). Add a row by appending to a group's `rows`. There are no competitor columns: the site
// makes no claims about other products.

export type Cell = boolean | string | { text: string; partial?: boolean; note?: number };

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
  { key: 'pro', name: 'JoobQ Pro', sub: 'Commercial shard, Pro key' },
  { key: 'console', name: 'JoobQUI', sub: 'Self-hosted, licensed' },
];

/** The column the table highlights: everything, self-hosted. */
export const highlightedColumn: ComparisonColumn['key'] = 'console';

export const comparisonNotes = [
  // pricing.ts: every licensed deployment's check-in returns a paid Pro key.
  'Needs a JoobQ Pro key on the server. Every paid self-hosted licence includes one; the 14-day trial, once per organization, includes one too.',
  // src/services/licensing/contracts.cr: SSO in the Enterprise tier.
  'Single sign-on is in the Enterprise tier.',
  // docs/site/operate/licence.md, licensing client heartbeat.
  'The server checks in with the licence portal every 15 minutes (version, active users, worker count, the Pro features in use, an instance id). Jobs, payloads and accounts stay in your Redis and PostgreSQL.',
];

export const comparison: ComparisonGroup[] = [
  {
    group: 'At a glance',
    rows: [
      { feature: 'Self-hosting', oss: 'In your process, on your Redis', pro: 'In your process, on your Redis', console: { text: 'Your servers, Docker Compose', note: 3 } },
      // joobqui sdks/ + src/endpoints/api/sdk_endpoints.cr (the gateway the SDKs call).
      { feature: 'Polyglot workers', oss: 'Crystal', pro: 'Crystal', console: `+ ${languageCount.sdks} SDK languages via /api/v1/sdk` },
      { feature: 'Native sagas and signals', oss: false, pro: true, console: { text: 'Inspect, signal, cancel, re-drive', note: 1 } },
      { feature: 'Encrypted payloads (AES-256-GCM)', oss: '`encrypted_property`', pro: true, console: 'SDK `encrypted_fields`; shown as [encrypted]' },
      { feature: 'RBAC, SSO and audit log', oss: false, pro: false, console: { text: '3 roles · OIDC · TOTP · audit', note: 2 } },
      { feature: 'Licensing', oss: 'MIT, free', pro: { text: 'Included with a paid licence', note: 1 }, console: 'Monthly or annual tiers, cancel any time' },
    ],
  },
  {
    group: 'Queues and jobs',
    rows: [
      // No part claims exactly-once: delivery is at least once everywhere (joobq-pro README "Guarantees and limits"; the
      // gateway requeues a task whose lease expires). Keep it the first row of the group.
      { feature: 'Delivery', oss: 'At least once', pro: 'At least once', console: 'At least once, SDK tasks under a lease' },
      { feature: 'Typed jobs, Redis queues, per-queue workers', oss: true, pro: true, console: 'Pause, resume, clear, resize' },
      { feature: `Retries with ${retry.noun}`, oss: true, pro: true, console: 'Retry and delete jobs' },
      { feature: 'Dead-letter set and redrive', oss: true, pro: true, console: 'Bulk redrive and purge' },
      { feature: 'Delayed, recurring and cron jobs', oss: true, pro: true, console: 'Pause, resume, run now' },
      // joobqui sdk_gateway.cr (claim_tasks, queue_throttle): only queues defined in the server's own JoobQ config.
      { feature: 'Queue throttling (per queue, at claim)', oss: true, pro: true, console: 'SDK queues the server’s JoobQ config defines' },
      // joobq ships no OpenAPI file (docs/openapi.yaml does not exist); its management API is off by default and
      // needs the JOOBQ_API_*_TOKEN bearer tokens. JoobQUI serves Azu::OpenAPI.document at /api/v1/openapi.json.
      { feature: 'HTTP management API', oss: 'Bearer tokens, no OpenAPI file', pro: 'Same as JoobQ', console: 'OpenAPI 3.1, /api/v1' },
      // joobq src/joobq/middlewares/timeout.cr: a job past `expires` is dead-lettered before it runs. It is a deadline for
      // starting, not a limit on how long a job runs: the open-source engine has no execution timeout.
      { feature: 'Job expiry (a job past its deadline is not started)', oss: true, pro: true, console: false },
      // joobqui sdk_gateway.cr: POST /sdk/jobs/batch (Core, 1 to 500 jobs), unique `while_locked` Core, the two release
      // modes, POST /sdk/rate-limit and POST /sdk/batches (callbacks as jobs) answer 402 pro_required without a Pro key.
      // joobq-pro: Batch (callbacks), UniqueJobs, RateLimiter, Timeout.
      { feature: 'Batch enqueue', oss: false, pro: false, console: 'SDK `enqueue_many`, 1 to 500 jobs' },
      { feature: 'Batches with completion callbacks', oss: false, pro: true, console: 'SDK `create_batch`, callbacks run as jobs' },
      { feature: 'Unique jobs (enqueue deduplication)', oss: false, pro: { text: 'While a lock is held', partial: true }, console: 'SDKs: `while_locked`; the release modes need Pro' },
      { feature: 'Rate limiting (per key, across processes)', oss: false, pro: true, console: { text: 'SDK `rate_limit`', note: 1 } },
      // joobq-pro's Timeout is cooperative: the job is failed with JobTimeoutError, its fiber is not killed.
      { feature: 'Execution timeouts', oss: false, pro: { text: 'Cooperative: the job fails, its fiber is not killed', partial: true }, console: false },
    ],
  },
  {
    group: 'Durable workflows',
    rows: [
      { feature: 'Event-sourced history in Redis', oss: false, pro: true, console: 'Event history, time travel' },
      // joobqui: the gateway compiles SDK blueprints into engine definitions (templates/sdks/CONTRACT.md "Workflows").
      { feature: 'Workflows written with the SDKs', oss: false, pro: 'The engine conducts them', console: { text: jobsOnlySdks ? `Through the gateway (not ${jobsOnlySdks} yet)` : 'Through the gateway', note: 1 } },
      { feature: 'Sagas: compensation newest first', oss: false, pro: true, console: 'Cancel with compensation' },
      { feature: 'Signals, queries, timers, child workflows', oss: false, pro: true, console: 'Signal, query' },
      { feature: 'Validated updates', oss: false, pro: 'Handlers in all; named validators in Crystal', console: 'Send updates' },
      { feature: 'Deterministic replay and migration', oss: false, pro: true, console: 'Replay, migrate (dry run)' },
      { feature: 'Continue-as-new', oss: false, pro: true, console: 'Continue a run now' },
      { feature: 'Cancellation scopes', oss: false, pro: true, console: 'Cancel one scope' },
      { feature: 'Worker build ids', oss: false, pro: { text: 'Crystal workers', partial: true }, console: 'Promote, retire, re-pin' },
      { feature: 'Search attributes and workflow schedules', oss: false, pro: true, console: 'Filter runs, manage schedules' },
      { feature: 'Bulk operations with dry run', oss: false, pro: false, console: { text: 'Up to 200 ids or a filter', note: 1 } },
    ],
  },
  {
    group: 'Operations and security',
    rows: [
      // joobq src/joobq/latency.cr records the run-time histogram (joobq:stats:latency); JoobQUI's
      // src/services/api/latency_sampler.cr reads it for the charts.
      { feature: 'Latency percentiles (p50 / p95 / p99)', oss: { text: 'Histogram in Redis', partial: true }, pro: true, console: { text: 'Live charts, 1 min to 7 days', note: 1 } },
      // joobqui server.cr: no alert manager (and no /alerts* routes) without a Pro key; channels exist either way.
      { feature: 'Alert rules', oss: false, pro: true, console: { text: 'Rules, acknowledgement', note: 1 } },
      { feature: 'Email, Slack, PagerDuty and signed webhook channels', oss: false, pro: false, console: 'They deliver Pro alerts' },
      { feature: 'Prometheus metrics endpoint', oss: false, pro: false, console: '/metrics' },
      { feature: 'Roles, API tokens and audit log', oss: false, pro: false, console: 'viewer · operator · admin' },
      // docs/site/operate/audit-streaming.md: Enterprise only (403 enterprise_required otherwise).
      { feature: 'Audit log streaming to a SIEM', oss: false, pro: false, console: 'Enterprise tier, NDJSON over HTTPS' },
      { feature: 'TOTP two-factor and OIDC single sign-on', oss: false, pro: false, console: { text: 'TOTP; SSO', note: 2 } },
      { feature: 'Secret-looking payload keys masked', oss: false, pro: 'History archive redaction', console: 'Every view and export' },
    ],
  },
];
