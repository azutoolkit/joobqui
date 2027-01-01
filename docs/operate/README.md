# Self-hosted server

A self-hosted JoobQUI is one binary, `joobqui-selfhosted` (`./joobqui` inside the image), with PostgreSQL and Redis
beside it. It serves the console at `/ui/`, the API at `/api/v1`, the SDK gateway at `/api/v1/sdk` and Prometheus
metrics at `/metrics`. This section is for the people who run it; [Workers](../workers/README.md) is the same for the processes
that run your jobs.

![The console's Overview page: active workflows, jobs per second, failed jobs, worker nodes, p99 latency, throughput and latency charts.](../screenshots/overview-light.webp)

*The console a self-hosted server serves at /ui/ (mock data).*

## Find your page

- [**Deploy**](./deploy/README.md): What the server needs, the setup page, Docker Compose, a single container, unattended installs, TLS and proxies, first sign-in.
- [**Scale**](./scale/README.md): More instances behind a load balancer, what runs once, connection pools, Redis and PostgreSQL capacity, limits.
- [**Manage**](./lifecycle.md): Start, check and stop, settings, access, monitoring, [the dashboard of a running server](./look-at-production.md), backups, secrets, upgrades.
- [**Troubleshoot**](../troubleshooting/README.md): Find a symptom or an error code and what to do about it.

## What runs

| Process | Command | What it does |
|---|---|---|
| Server | `./joobqui` | The console, the API, the SDK gateway, the live stream, alerts, retention and the schedule runner. Applies the database migrations when it starts. |
| Task | `./joobqui accounts:create ...`, `doctor`, `migrate`, ... | Runs once and exits. See [Start, check, stop](./lifecycle.md). |

Workers are separate processes of your own: see [Workers](../workers/README.md).

## What it needs

| What | Why |
|---|---|
| A volume at `/data` (`JOOBQUI_DATA_DIR`) | The settings the setup page saves, encrypted: the connections, the public address and the secrets the server generates. Back it up with the database: see [Backups and retention](./retention.md). |
| PostgreSQL | Accounts, API tokens, the audit log, notification channels and the console's settings. The database must exist; the server creates its tables. |
| Redis 6.2 or newer | Queues, workflow histories, the live stream, session revocations, throttles, leases, schedule state. One host or a unix socket: no Sentinel or Cluster. See [Capacity](./scale/capacity.md#redis). |
| HTTPS in front | The server speaks plain HTTP on port 4000. Put a TLS proxy or load balancer in front: see [TLS and proxies](./deploy/proxy.md). |

The server needs no outbound access to JoobQ: it has no licence to fetch and makes no call to us. Its only outbound
connections are the ones you configure (mail, alert webhooks, single sign-on, audit streaming).

Everything else is a setting with a default. Settings are changed on the console's **Settings** page or given as
environment variables, which always win: see [Settings in the console](./configuration.md) and the
[Configuration reference](../reference/configuration.md).

## Health

`GET /readyz` (and `HEAD`) is public and is what a load balancer should check (`/healthz` says only that the process
answers); `GET /joobq/health/check` still works, and every other path under `/joobq` answers `404`. `GET /api/v1/capabilities` (public) says what this server can do.
