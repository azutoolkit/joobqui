---
description: What a self-hosted server serves with only Core, what needs a JoobQ Pro key, and what happens when the key arrives, expires or is revoked.
---

# What runs without a Pro key

*Self-hosted · Core · Pro · JoobQUI*

A licensed server boots and serves every Core route without a JoobQ Pro key. `GET /api/v1/capabilities` (public) reports
`features.pro: false`, and the console hides the Pro pages.

| Core (no Pro key) | Pro |
| --- | --- |
| Jobs: enqueue, batch enqueue (`enqueue_many`, 1 to 500 jobs), delays, `run_at_ms`, retries with backoff, non-retryable errors | Workflows: steps conducted by the engine, sagas, signals, timers, queries, child workflows, `only_if`, continue-as-new, client reads |
| Unique jobs with `while_locked` (a `unique_key` held for `unique_ttl_ms`) | Unique jobs with `until_executing` and `until_executed` |
| Queue throttling, pause, resume, concurrency | Rate limiting (`rate_limit(key, limit, period_ms)`) |
| Dead letters, payload encryption, worker middleware | Batches with completion callbacks (Crystal only) |
| Job schedules (cron or every, from code or YAML) | Workflow schedules (made in the console; the SDKs register job schedules only) |
| Accounts, roles, tokens, two-factor authentication, single sign-on (by licence tier), audit log, retention, `/metrics` | Alert rules and their notifications |
| | Search attributes, run history and archive, worker build ids, bulk workflow actions |

Queue throttling is not rate limiting: a throttle (`{limit, period}`) belongs to a queue and is applied by the server when
a worker claims tasks, and only for queues the server's own JoobQ configuration defines; rate limiting is a call your
code makes for any key, answered `{allowed, retry_after_ms}`.

## Without a Pro key

- The **SDK gateway's Pro routes** answer `402 Payment Required` with the error code `pro_required`: starting, signalling
  and reading workflows, registering blueprints, `rate-limit`, a `workflow` schedule, and an enqueue with `unique_mode`
  `until_executing` or `until_executed`. A plain enqueue, poll and acknowledgement of jobs never are.
- The **console's Pro routes** (`/api/v1/workflows*`, `/api/v1/workflow-*`, `/api/v1/alerts*`) are not registered: they
  answer like unknown paths.

## When the key changes

The server builds its Pro objects when it starts, from the key it has then (`JOOBQ_PRO_LICENSE`, or the key the portal
handed out on an earlier heartbeat, which the server keeps in Redis). So:

- a key that arrives later serves the Pro routes after the next restart;
- objects built while the key was valid keep running after it expires, but the checks made on every call stop:
  `rate-limit` and the unique release modes answer `402` from the key's expiry, and the next start comes up without Pro;
- when the portal returns no usable key at a heartbeat, the server clears the stored key, so Pro is off at the next
  start.

## Crystal applications

JoobQ Core needs no key. Every JoobQ Pro entry point checks the key itself and raises `JoobQPro::LicenseError` without one
(`Workflows::Client.new`, `Workflows::Worker.new`, `Workflows::Schedules.new`, `RateLimiter.reserve`, the unique-job and
batch services, `JoobQ::Timeout.run`, the metrics and the alert manager). Pro reads the key from
`JoobQPro::Licensing.key=`, else `JOOBQ_PRO_LICENSE`, else the file named by `JOOBQ_PRO_LICENSE_FILE`, and verifies it
offline. A developer key is refused where `CRYSTAL_ENV` or `JOOBQ_ENV` is `production`.
