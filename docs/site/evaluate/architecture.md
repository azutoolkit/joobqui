# Architecture and deployment

```mermaid
flowchart LR
  subgraph yours["Your network"]
    direction LR
    browser["Browser<br/>JoobQUI console /ui/"]
    sdk["SDK workers and producers<br/>Python · TypeScript · Ruby · Go<br/>Rust · Java · PHP · .NET"]
    crystal["Crystal workers<br/>JoobQ + JoobQ Pro"]
    subgraph server["joobqui-selfhosted · one or more instances"]
      api["Console API<br/>/api/v1"]
      gateway["SDK gateway<br/>/api/v1/sdk"]
      engine["Workflow engine<br/>conducts SDK runs · Pro"]
      background["Schedule runner · retention<br/>alerts · licence heartbeat"]
    end
    queueworker["Queue worker<br/>joobqui-selfhosted --worker"]
    redis[("Redis 6.2+<br/>queues · leases · histories")]
    postgres[("PostgreSQL<br/>accounts · tokens · audit")]
  end
  portal["JoobQ portal<br/>app.joobq.io"]
  browser -- "HTTPS · session cookie" --> api
  sdk -- "HTTPS · SDK token · long-poll" --> gateway
  api --> postgres
  api --> redis
  gateway --> redis
  engine --> redis
  crystal --> redis
  queueworker --> redis
  background -- "every 15 min" --> portal
```

<p class="diagram-caption">The processes of a self-hosted deployment and what each one talks to. Only the server reaches
the portal, and only to renew its licence and Pro key.</p>

## Processes

| Process | Command | What it does |
|---|---|---|
| Web | `joobqui-selfhosted` | The console's API (`/api/v1`) and static files (`/ui/`), the SDK gateway (`/api/v1/sdk`), the live stream, the schedule runner, retention, alert rules and notifications (with a Pro key), the licence heartbeat. Applies the database migrations at start. With a Pro key it also conducts the SDK workflows (`JOOBQUI_WORKFLOW_ENGINE`, on by default). |
| Queue worker | `joobqui-selfhosted --worker` | JoobQ's queue workers for the Crystal job classes the server defines, and the schedule runner. Serves no HTTP. |
| Your SDK workers | your own process | Register job and workflow handlers and long-poll the gateway with `JOOBQUI_SDK_TOKEN`. |
| Your Crystal workers | your own process | Run JoobQ jobs and JoobQ Pro workflows against the same Redis. |

The command-line tasks (`accounts:create`, `license:status`, `doctor`, ...) run instead of the server: see
[Command line](/reference/cli).

## What lives where

- **PostgreSQL** (`DATABASE_URL`) holds what must survive: accounts, recovery codes, API tokens (only their SHA-256
  hashes), the audit trail, notification channels (their URLs and keys sealed with `JOOBQUI_SECRETS_KEY`) and the
  migration history.
- **Redis** holds the working state: queues, delayed and running jobs, dead letters, counters, the worker registry,
  workflow histories, SDK leases and waits, session revocations, throttles, invites, schedule state and leader leases.
  Nothing in Redis is the only copy of an account, a token or the audit trail.

Redis 5 or newer is needed by the server's own throttles; the SDK gateway claims tasks with `LMOVE`, which needs Redis
6.2. Use a `noeviction` or `volatile-*` policy (the bundled Compose file runs Redis with `--appendonly yes` and
`--maxmemory-policy noeviction`). Sentinel and Cluster are not supported.

## Several instances

Run more `joobqui-selfhosted` instances behind a load balancer for more workers or more console users. Their state is
in Redis and PostgreSQL: sessions are signed cookies, SDK leases and waits are claimed atomically by whichever instance
gets there first, and the work that must run once (alert notifications, audit purge) takes a leader lease. No sticky
sessions are needed. Per instance: the telemetry history, the request counters of `/metrics` and the state of alerts
(an acknowledgement sent to another instance answers `404`). See [Workers and instances](/operate/workers).

## Why the SDKs talk to a gateway

Direct Redis access for the SDKs was considered and declined (`templates/sdks/CONTRACT.md`): the rules for retries,
dead letters, leases, delayed jobs, durable waits and checkpoints have one implementation; joobq-pro's storage format
stays private; workers never hold the Redis credentials or the sealing keys; enqueues and starts are audited and queue
pauses and concurrency limits apply. More throughput comes from more server instances, not a separate gateway image.

## Deployment models

| Product | Entry point | What it is |
|---|---|---|
| Self-hosted | `joobqui-selfhosted` (`Dockerfile.selfhosted`) | The console API and the SDK gateway behind the deployment licence gate; accounts in your PostgreSQL. This site documents it. |
| Operations agent | `joobqui-agent` (`Dockerfile.agent`) | The same API behind an operations gate, without browser login, the static console or the licence gate, plus a queue worker. |
| SaaS control plane | `joobqui` (`Dockerfile`) | The multi-tenant portal at app.joobq.io: organizations, licences, Pro keys. Documented for maintainers in `docs/control-plane/`. |
