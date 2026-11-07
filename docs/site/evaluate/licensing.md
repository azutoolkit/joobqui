# Licensing: Core and Pro

A self-hosted deployment deals with two keys. They are checked offline: no call to the portal decides whether a request
is served.

| Key | Where it comes from | What it unlocks | Without it |
|---|---|---|---|
| **Deployment licence** (`jq_lic_...`, `JOOBQUI_LICENSE` or `JOOBQUI_LICENSE_FILE`) | app.joobq.io, Self-Hosted License & Deployments | The console and `/api/v1` of a self-hosted server; single sign-on when the tier includes it | The console's operations routes and `/metrics` answer `402 paid_license_required`; single sign-on answers `402 sso_upgrade_required`. The SDK gateway keeps serving |
| **JoobQ Pro key** (`JOOBQ_PRO_LICENSE`, or handed out by the portal) | The portal: paid, trial (at most 14 days) or developer (free, refused in production) | Every Pro feature | Core keeps working; the Pro routes of the SDK gateway answer `402 pro_required`, the console's Pro routes are not served |

## Core and Pro

| Core (no Pro key) | Pro |
|---|---|
| Jobs: enqueue, [batch enqueue](/develop/batches), delays, `run_at_ms`, `expires_ms`, `timeout_ms`, retries with backoff, non-retryable errors | [Workflows](/develop/workflows/): steps conducted by the engine, sagas, signals, timers, queries, client reads, step options |
| [Unique jobs](/develop/unique-jobs) with `while_locked` (a `unique_key` held for `unique_ttl_ms`) | Unique jobs with `until_executing` and `until_executed` |
| [Queue throttling](/develop/throttling), pause, resume, concurrency | [Rate limiting](/develop/rate-limiting) (`rate_limit(key, limit, period_ms)`) |
| [Dead letters](/develop/dead-letters), [payload encryption](/develop/encryption), [worker middleware](/develop/middleware) | [Batches with completion callbacks](/develop/batches) (Crystal) |
| [Job schedules](/develop/schedules) (cron or every, from code or YAML) | [Workflow schedules](/develop/schedules#workflow-schedules) |
| Accounts, roles, tokens, two-factor authentication, single sign-on, audit log, retention, `/metrics` | [Alert rules](/develop/alerts) and their notifications |
| | Search attributes, run history and archive, worker build ids, bulk workflow actions |

The full list, with the exact routes and fields, is the [Pro features index](/reference/pro-index), built from the code.

## What the server does without a Pro key

- It **boots** and serves every Core route. `GET /api/v1/capabilities` reports `features.pro: false` (and the workflow
  features off), so the console hides the Pro pages.
- The **SDK gateway's Pro routes** answer `402 Payment Required` with the error code `pro_required`: starting,
  signalling and reading workflows, registering blueprints, `rate-limit`, a `workflow` schedule, and an enqueue with
  `unique_mode` `until_executing` or `until_executed`. A plain enqueue, poll and ack of jobs never are.
- The **console's Pro routes** (`/api/v1/workflows*`, `/api/v1/workflow-*`, `/api/v1/alerts*`) are not registered.

## When the key changes

The server builds its Pro objects (the workflow engine client, the alert manager, workflow schedules) **when it starts**,
from the key it has then: `JOOBQ_PRO_LICENSE`, or the key the portal handed out on an earlier run, which the server keeps
in Redis and adopts at start. So:

- a key that arrives later, for example on the first licence heartbeat of a new deployment, serves the Pro routes after
  the next restart;
- objects built while the key was valid keep running after it expires (joobq-pro checks the key when an object is built),
  but the checks made on every call stop: `rate-limit` and the unique release modes answer `402` from the key's expiry,
  and the next start comes up without Pro;
- when the portal returns no usable key at a heartbeat (revoked, unpaid), the server clears the stored key, so Pro is
  off at the next start. Core keeps working throughout.

The deployment licence is renewed every 15 minutes by a heartbeat to the portal (`license:refresh` runs one now), and a
portal that cannot be reached does not end a paid period for up to 7 days after the last heartbeat that succeeded. See
[Licence and Pro key](/operate/licence).

## Crystal applications

JoobQ Core needs no key. Every JoobQ Pro entry point checks the key itself and raises `JoobQPro::LicenseError` without
one: `Workflows::Client.new`, `Workflows::Worker.new`, `Workflows::Schedules.new`, `RateLimiter.reserve`, the unique-job
and batch services, `JoobQ::Timeout.run`, the metrics and the alert manager. Pro reads the key from
`JoobQPro::Licensing.key=`, else `JOOBQ_PRO_LICENSE`, else the file named by `JOOBQ_PRO_LICENSE_FILE`, and verifies it
offline. A developer key is refused where `CRYSTAL_ENV` or `JOOBQ_ENV` is `production`.

[Troubleshooting: 402 pro_required](/troubleshooting/#_402-pro-required)
