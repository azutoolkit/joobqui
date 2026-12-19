# Licensing: Core and Pro

A self-hosted deployment deals with one key, the JoobQUI licence, and you do not copy it. The server checks it itself:
no request waits on the portal.

JoobQ Core and JoobQ Pro are both open source: one Crystal shard, `joobq`, under the MIT licence. From JoobQ 0.9.0
JoobQ Pro is part of that shard and needs no key. What is licensed is JoobQUI: the console and the server that the
SDKs for the other nine languages connect to. A paid plan is that console and server, its deployments, and support.
JoobQ can be tried with one 14-day trial per organization: it
[licenses one server](/licensing/pro-keys#run-a-server-on-the-trial), with no card, until the trial ends.

| | The JoobQUI licence |
|---|---|
| Where it comes from | **Sign in with JoobQ** on the server's setup page: the server fetches it from app.joobq.io and keeps it in its data volume |
| What it unlocks | The console and `/api/v1` of a self-hosted server; single sign-on when the tier includes it (`402 sso_upgrade_required` when it does not) |
| Without one | The server serves only its setup page |
| With one that is not eligible (unpaid, expired, or the server is disabled) | The console's operations routes and `/metrics` answer `402 paid_license_required`. The SDK gateway keeps serving |

## Which answer a request gets

```mermaid
flowchart TD
  request["A request to the server"] --> sdk(["Under /api/v1/sdk?"])
  sdk -- "yes: SDK gateway" --> gateway["Served, Core and Pro routes alike"]
  sdk -- "no: console API" --> open(["Sign-in, accounts, users, tokens, 2FA,<br/>recovery, /license, /capabilities,<br/>/openapi.json?"])
  open -- "yes" --> served["Served"]
  open -- "no" --> licence(["Licence eligible?"])
  licence -- "no" --> lic402["402 paid_license_required<br/>(also /metrics)"]
  licence -- "yes" --> served2["Served, the workflow and<br/>alert routes included"]
```

<p class="diagram-caption">The licence gates the console. Workers on the SDK gateway never need it, and no route asks
for a JoobQ Pro key.</p>

## Core and Pro

The two names say where a feature comes from. **Pro** is JoobQ Pro, the part of the `joobq` shard a Crystal
application loads with `require "joobq/pro"`; **Core** is the rest. Neither needs a key, and a running JoobQUI server
always has both: workflows, batches, rate limits, the unique-job release modes, latency percentiles and alerts
included. The pages keep the Pro badge so that you can tell the two apart.

| Core | Pro |
|---|---|
| Jobs: enqueue, [batch enqueue](/develop/batches), delays, `run_at_ms`, `expires_ms`, `timeout_ms`, retries with backoff, non-retryable errors | [Workflows](/develop/workflows/): steps conducted by the engine, sagas, signals, timers, queries, client reads, step options |
| [Unique jobs](/develop/unique-jobs) with `while_locked` (a `unique_key` held for `unique_ttl_ms`) | Unique jobs with `until_executing` and `until_executed` |
| [Queue throttling](/develop/throttling), pause, resume, concurrency | [Rate limiting](/develop/rate-limiting) (`rate_limit(key, limit, period_ms)`) |
| [Dead letters](/develop/dead-letters), [payload encryption](/develop/encryption), [worker middleware](/develop/middleware) | [Batches with completion callbacks](/develop/batches) (`create_batch`, and `JoobQPro::Batch` in Crystal) |
| [Job schedules](/develop/schedules) (cron or every, from code or YAML) | [Workflow schedules](/develop/schedules#workflow-schedules) |
| Accounts, roles, tokens, two-factor authentication, single sign-on (Enterprise plan), audit log, retention, `/metrics` | [Alert rules](/develop/alerts) and their notifications |
| | Search attributes, run history and archive, worker build ids, bulk workflow actions |

The full list, with the exact routes and fields, is the [Pro features index](/reference/pro-index), built from the code.

## The licence over time

```mermaid
stateDiagram-v2
  [*] --> Eligible: connected with Sign in with JoobQ
  [*] --> Unlicensed: not connected, or a licence that does not verify
  Eligible --> Eligible: a check-in every 15 min renews the licence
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
check-in. See [Licence](/operate/licence).

## Crystal applications

A Crystal application uses the `joobq` shard directly, on Redis: `require "joobq"` for Core, then
`require "joobq/pro"` for Pro. It needs no key. See [SDKs: install and connect](/develop/#crystal).

## Servers before 0.9.0

A server or a worker built before 0.9.0 still needs a second key, the JoobQ Pro key: without a valid one its Pro routes
answer `402 pro_required`. The portal keeps issuing that key with the licence check-in, and it has no effect on a
server and workers at 0.9.0 or later. See
[JoobQ Pro keys for servers before 0.9.0](/licensing/pro-keys#servers-before-0-9-0) and
[Troubleshooting: 402 pro_required](/troubleshooting/licence#_402-pro-required).
