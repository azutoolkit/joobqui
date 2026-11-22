# Licensing: Core and Pro

A self-hosted deployment deals with two keys, and you copy neither. The server checks them itself: no request waits on the portal.

The free offering is the open-source JoobQ Core library. The self-hosted console needs a paid deployment licence, and
JoobQ can be tried with one 14-day trial per organization: it [licenses one server](/licensing/pro-keys#run-a-server-on-the-trial),
with JoobQ Pro and no card, until the trial ends.

| Key | Where it comes from | What it unlocks | Without it |
|---|---|---|---|
| **Deployment licence** | **Sign in with JoobQ** on the server's setup page: the server fetches it from app.joobq.io and keeps it in its data volume | The console and `/api/v1` of a self-hosted server; single sign-on when the tier includes it | The console's operations routes and `/metrics` answer `402 paid_license_required`; single sign-on answers `402 sso_upgrade_required`. The SDK gateway keeps serving |
| **JoobQ Pro key** (arrives with the licence check-in, or `JOOBQ_PRO_LICENSE`) | The portal: paid (with the deployment's licence) or trial (during the organization's 14-day trial, once). A Pro key works only for the deployment and organization it was issued to | Every Pro feature | Core keeps working; the Pro routes of the SDK gateway answer `402 pro_required`, the console's Pro routes are not served |

## Which answer a request gets

```mermaid
flowchart TD
  request["A request to the server"] --> sdk(["Under /api/v1/sdk?"])
  sdk -- "yes: SDK gateway" --> proRoute(["A Pro route? workflows, blueprints,<br/>rate-limit, batches, unique release modes,<br/>workflow schedule"])
  proRoute -- "no" --> core["Served: Core"]
  proRoute -- "yes" --> proKey(["Pro key valid?"])
  proKey -- "yes" --> pro["Served: Pro"]
  proKey -- "no" --> pro402["402 pro_required"]
  sdk -- "no: console API" --> open(["Sign-in, accounts, users, tokens, 2FA,<br/>recovery, /license, /capabilities,<br/>/openapi.json?"])
  open -- "yes" --> served["Served"]
  open -- "no" --> licence(["Deployment licence eligible?"])
  licence -- "no" --> lic402["402 paid_license_required<br/>(also /metrics)"]
  licence -- "yes" --> consolePro(["A console Pro route?<br/>/workflows*, /workflow-*, /alerts*"])
  consolePro -- "no, or Pro key at start" --> served2["Served"]
  consolePro -- "yes, no Pro key at start" --> unknown["Not registered:<br/>answered like an unknown path"]
```

<p class="diagram-caption">The deployment licence gates the console; the Pro key gates the Pro routes. Workers on the SDK
gateway never need the deployment licence.</p>

## Core and Pro

| Core (no Pro key) | Pro |
|---|---|
| Jobs: enqueue, [batch enqueue](/develop/batches), delays, `run_at_ms`, `expires_ms`, `timeout_ms`, retries with backoff, non-retryable errors | [Workflows](/develop/workflows/): steps conducted by the engine, sagas, signals, timers, queries, client reads, step options |
| [Unique jobs](/develop/unique-jobs) with `while_locked` (a `unique_key` held for `unique_ttl_ms`) | Unique jobs with `until_executing` and `until_executed` |
| [Queue throttling](/develop/throttling), pause, resume, concurrency | [Rate limiting](/develop/rate-limiting) (`rate_limit(key, limit, period_ms)`) |
| [Dead letters](/develop/dead-letters), [payload encryption](/develop/encryption), [worker middleware](/develop/middleware) | [Batches with completion callbacks](/develop/batches) (`create_batch`, and `JoobQPro::Batch` in Crystal) |
| [Job schedules](/develop/schedules) (cron or every, from code or YAML) | [Workflow schedules](/develop/schedules#workflow-schedules) |
| Accounts, roles, tokens, two-factor authentication, single sign-on (Enterprise plan), audit log, retention, `/metrics` | [Alert rules](/develop/alerts) and their notifications |
| | Search attributes, run history and archive, worker build ids, bulk workflow actions |

The full list, with the exact routes and fields, is the [Pro features index](/reference/pro-index), built from the code.

## What the server does without a Pro key

- It **boots** and serves every Core route. `GET /api/v1/capabilities` reports `features.pro: false` (and the workflow
  features off), so the console hides the Pro pages.
- The **SDK gateway's Pro routes** answer `402 Payment Required` with the error code `pro_required`: starting,
  signalling and reading workflows, registering blueprints, `rate-limit`, batches, a `workflow` schedule, and an enqueue with
  `unique_mode` `until_executing` or `until_executed`. A plain enqueue, poll and ack of jobs never are.
- The **console's Pro routes** (`/api/v1/workflows*`, `/api/v1/workflow-*`, `/api/v1/alerts*`) are not registered.

## When the key changes

The server turns its Pro features on **when it starts**, with the key it has then. So:

- a key that arrives later, for example on the first check-in of a new deployment, serves the Pro routes after the next
  restart;
- when a key is no longer renewed (the deployment is unpaid, or cannot reach the portal) the server keeps it. Once it
  has expired and its 7-day grace has passed (a paid key; a trial key has none), new Pro work answers `402`: starting
  a workflow run, writing a workflow schedule, creating a batch. Rate limits, unique jobs and runs already in flight
  keep working. See [what a lapsed key still allows](/operate/licence);
- when the deployment is disabled or its Pro entitlement is withdrawn, the server drops its Pro key, so every Pro route
  answers `402` and Pro is off at the next start. Core keeps working throughout.

```mermaid
stateDiagram-v2
  [*] --> Eligible: connected with Sign in with JoobQ
  [*] --> Unlicensed: not connected, or a licence that does not verify
  Eligible --> Eligible: a check-in every 15 min renews the key
  Eligible --> Grace: portal unreachable (after a successful check-in)
  Grace --> Eligible: a check-in succeeds
  Grace --> Lapsed: 7 days without a successful check-in, or paid_until passed
  Eligible --> Lapsed: unpaid or disabled
  Lapsed --> Eligible: renewed, then a refresh or the next check-in
  note right of Lapsed
    console operations and /metrics answer 402 paid_license_required;
    the SDK gateway keeps serving
  end note
```

<p class="diagram-caption">The deployment licence over time.</p>

The deployment licence is renewed every 15 minutes when the server checks in with the portal (`license:refresh` checks
in now), and a portal that cannot be reached does not end a paid period for up to 7 days after the last successful
check-in. See [Licence and Pro key](/operate/licence).

## Crystal applications

JoobQ Core needs no key. Every JoobQ Pro entry point checks the key itself and raises `JoobQPro::LicenseError` without
one: `Workflows::Client.new`, `Workflows::Worker.new`, `Workflows::Schedules.new`, `RateLimiter.reserve`, the unique-job
and batch services, `JoobQ::Timeout.run`, the metrics and the alert manager. Pro reads the key from
`JoobQPro::Licensing.key=`, else `JOOBQ_PRO_LICENSE`, else the file named by `JOOBQ_PRO_LICENSE_FILE`. The key is the one the
portal issued to this deployment: a paid key, or a trial key during the organization's 14-day trial.

[Troubleshooting: 402 pro_required](/troubleshooting/licence#_402-pro-required)
