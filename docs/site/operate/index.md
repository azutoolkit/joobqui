# Self-hosted server

A self-hosted JoobQUI is one binary, `joobqui-selfhosted` (`./joobqui` inside the image), with PostgreSQL and Redis
beside it. It serves the console at `/ui/`, the API at `/api/v1`, the SDK gateway at `/api/v1/sdk` and Prometheus
metrics at `/metrics`. This section is for the people who run it; [Workers](/workers/) is the same for the processes
that run your jobs.

<Screenshot name="overview" alt="The console's Overview page: active workflows, jobs per second, failed jobs, worker nodes, p99 latency, throughput and latency charts." caption="The console a self-hosted server serves at /ui/ (mock data)." />

## Find your page

<CardGrid>
<Card title="Deploy" link="/operate/deploy/" icon="rocket">What the server needs, the setup page, Docker Compose, a single container, unattended installs, TLS and proxies, first sign-in.</Card>
<Card title="Scale" link="/operate/scale/" icon="network">More instances behind a load balancer, what runs once, connection pools, Redis and PostgreSQL capacity, limits.</Card>
<Card title="Manage" link="/operate/lifecycle" icon="terminal">Start, check and stop, settings, licence, access, monitoring, backups, secrets, upgrades.</Card>
<Card title="Licensing" link="/licensing/" icon="key">How the server registers with the JoobQ portal, and how licences and servers are managed there.</Card>
<Card title="Troubleshoot" link="/troubleshooting/" icon="activity">Find a symptom or an error code and what to do about it.</Card>
</CardGrid>

## What runs

| Process | Command | What it does |
|---|---|---|
| Server | `./joobqui` | The console, the API, the SDK gateway, the live stream, alerts, retention and the schedule runner. Applies the database migrations when it starts. |
| Task | `./joobqui accounts:create ...`, `doctor`, `migrate`, ... | Runs once and exits. See [Start, check, stop](./lifecycle.md). |

Workers are separate processes of your own: see [Workers](/workers/).

## What it needs

| What | Why |
|---|---|
| A volume at `/data` (`JOOBQUI_DATA_DIR`) | The settings the setup page saves, encrypted: the licence, the connections, the public address and the secrets the server generates. Back it up with the database: see [Backups and retention](./retention.md). |
| PostgreSQL | Accounts, API tokens, the audit log, notification channels and the console's settings. The database must exist; the server creates its tables. |
| Redis 6.2 or newer | Queues, workflow histories, the live stream, session revocations, throttles, leases, schedule state. One host or a unix socket: no Sentinel or Cluster. See [Capacity](./scale/capacity.md#redis). |
| HTTPS in front | The server speaks plain HTTP on port 4000. Put a TLS proxy or load balancer in front: see [TLS and proxies](./deploy/proxy.md). |
| Outbound HTTPS to app.joobq.io | The server fetches and renews its licence there every 15 minutes. See [Licence and Pro key](./licence.md). |

Everything else is a setting with a default. Settings are changed on the console's **Settings** page or given as
environment variables, which always win: see [Settings in the console](./configuration.md) and the
[Configuration reference](/reference/configuration).

## Health

`GET /readyz` (and `HEAD`) is public and is what a load balancer should check (`/healthz` says only that the process
answers); `GET /joobq/health/check` still works, and every other path under `/joobq` answers `404`. `GET /api/v1/capabilities` (public) says what this server can do, including `features.pro`.
