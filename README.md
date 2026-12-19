# JoobQUI

**An Operator Console for JoobQ Job Queues and Workflows**

JoobQUI is a **Self-Hosted Operator Console** (`joobqui-selfhosted`, `Dockerfile.selfhosted`) for monitoring and operating [JoobQ](https://github.com/azutoolkit/joobq) background job queues and JoobQ Pro durable workflows (part of the same `joobq` shard) inside your own infrastructure, backed by a dedicated **Control Plane License & Deployment Portal** (`joobqui-control-plane`, `Dockerfile`) where customers purchase and renew seat-based licences; a self-hosted server connects itself to its organization with a **device code** an organization admin approves on the portal, or unattended with an **enrollment token** (no licence key to copy).

### Two-Binary Architecture

| Binary | Entrypoint | Dockerfile | Purpose |
| :--- | :--- | :--- | :--- |
| `bin/joobqui-selfhosted` | `src/self_hosted.cr` | `Dockerfile.selfhosted` | **Customer-managed Self-Hosted Console, Worker & CLI**: serves the operator console (`/ui/`), REST/WebSocket API (`/api/v1`), Prometheus metrics (`/metrics`), background queue/workflow workers (`--worker`, `--demo-worker`), and local account/license CLI (`accounts:*`, `invites:*`, `license:*`, `doctor`, `migrate`). |
| `bin/joobqui-control-plane` | `src/control.cr` | `Dockerfile` | **Creator-managed Control Plane License & Deployment Portal**: customer self-service sign-up, Stripe subscriptions (`Pro` monthly or yearly, `Enterprise` yearly; up to 3 extra Pro deployments added by an operator), connecting self-hosted servers by device code (`/ui/connect`, `/v1/licensing/device*`) or enrollment token (`/v1/licensing/enrollment-tokens`, `/v1/licensing/enroll`), deployment heartbeat & auto-renewal (`/v1/licensing/heartbeat`), and Platform Creator administration (`/v1/platform/*`). |


JoobQUI is a web console for monitoring and operating [JoobQ](https://github.com/azutoolkit/joobq) – live queue and worker state, jobs, dead letters, schedules, alerts and the durable workflows of JoobQ Pro (part of the `joobq` shard), behind a sign-in with roles, an audit log and optional two-factor authentication and single sign-on.

---

## 📚 Customer Documentation (Diátaxis)

Explore the [**JoobQUI Documentation Hub (`docs/README.md`)**](docs/README.md), organized around the four quadrants of the [Diátaxis framework](https://diataxis.fr/):

| Quadrant | Focus | Key Guides |
| :--- | :--- | :--- |
| **🎓 [Tutorials](docs/README.md#-tutorials--learn-by-doing)** | *Learn by doing* | [Your First 10 Minutes](docs/tutorials/01-first-10-minutes.md) · [Your First Durable Workflow](docs/tutorials/02-your-first-durable-workflow.md) · [Schedules & Alerts](docs/tutorials/03-schedules-and-alerts.md) |
| **🛠️ [How-To Guides](docs/README.md#%EF%B8%8F-how-to-guides--accomplish-a-goal)** | *Solve a task* | [Connect Your Environment](docs/how-to/connect-your-environment.md) · [Triage & Redrive Dead Letters](docs/how-to/triage-and-redrive-dead-letters.md) · [Operate Workflows in Production](docs/how-to/operate-workflows-in-production.md) · [Zero-Downtime Worker Builds](docs/how-to/zero-downtime-worker-builds.md) · [Seal Sensitive Payloads](docs/how-to/seal-sensitive-job-payloads.md) · [Configure RBAC, SSO & MFA](docs/how-to/configure-rbac-sso-and-mfa.md) · [Deploy Licensed Self-Hosted](docs/how-to/deploy-licensed-self-hosted.md) |
| **📖 [Reference](docs/README.md#-reference--look-up-the-facts)** | *Exact facts* | [Console & RBAC Matrix](docs/reference/console-and-rbac-matrix.md) · [Configuration & Env Vars](docs/reference/configuration-and-env-vars.md) · [CLI & Worker SDK](docs/reference/cli-and-worker-sdk.md) · [API, Webhooks & Metrics](docs/reference/api-and-webhooks.md) |
| **💡 [Explanation](docs/README.md#-explanation--understand-how--why)** | *How & why* | [Security model](docs/explanation/security-audit-and-redaction.md) · [Polyglot SDKs and the gateway](docs/explanation/how-workers-run-your-code.md) |

---

## 🌟 Overview

JoobQUI is a Crystal service built on the Azu web framework. Its only user interface is a Nuxt console (`frontend/`), which the service serves as static files under `/ui/`. The console uses SaaS `/v1` APIs. Operational JSON, downloads and WebSockets are scoped under `/v1/environments/:id/console/api/v1`; the private service preserves the existing `/api/v1` contract. SaaS Prometheus metrics are at `/metrics`.

The server-rendered HTML app that used to live in `src/` (Crinja page templates, the old dashboard, pricing and Stripe checkout, onboarding, legal and password pages) has been removed. `GET /` now redirects to `/ui/` and `GET /accounts/new` to `/ui/signup`.

### Why JoobQUI?

- **Real-Time Monitoring**: Live updates over a WebSocket stream: lifecycle events, throughput and latency percentiles
- **Queue Operations**: Pause, resume, clear and change the concurrency of a queue
- **Jobs and Dead Letters**: Look at waiting, delayed, retrying and running jobs, retry or delete them, re-drive or purge dead letters one by one or in bulk, export queues and dead letters as CSV or JSON
- **Durable Workflows**: A live graph per run, event history with time travel, signals, cancel, terminate, step retry and re-drive, and the same actions on many runs at once
- **Schedules**: See the cron and interval schedules from JoobQ's configuration, pause and resume them, run one now
- **Alerts**: Rules on the metrics the workers publish, acknowledgement, and notification channels (email, Slack, PagerDuty, signed webhooks)
- **Access control**: Roles (viewer, operator, admin), admin-managed API tokens, an audit log, TOTP two-factor authentication, OpenID Connect single sign-on
- **Workers**: See the registered worker nodes

---

## ✨ Key Features

### 📊 Overview

- **Live KPIs**: Throughput, queue depth and latency percentiles (p50, p95, p99), for all queues or one
- **Time windows**: 1 minute up to 7 days
- **Connection state**: The console shows whether its live stream is connected

### 🔀 Workflows

- **Runs**: List, filter by status or name, search by run id
- **Graph and timeline**: The steps of a run, drawn as a graph
- **Event history**: Every event of a run, with time travel (the page folds the history up to the scrubbed position)
- **Operator actions**: Start a registered workflow, signal, query, cancel (with compensation), terminate, retry a failed step, re-drive a finished run
- **Bulk bar**: Tick runs in the list (or select by filter) to terminate, cancel, signal or re-drive up to 200 at once; a dry run shows what would be acted on

### 📈 Queues, Jobs, Dead Letters and Workers

- **Queues**: Depth, throughput, pause / resume / clear, concurrency, CSV/JSON export
- **Jobs**: Waiting, delayed, retrying and running jobs with their payload (values of keys that look like secrets are masked, sealed fields show as `[encrypted]`), a job page, retry ("run now") and delete
- **Dead letters**: Browse, re-drive and purge, in bulk, with the outcome of each job reported; CSV/JSON export (at most 10,000 entries, no payloads in the CSV)
- **Workers**: The registered worker nodes, and whether they are reporting

### 🗓️ Schedules

The Schedules page lists the `schedulers:` of `config/joobq.production.yml` (cron patterns read in their time zone, and intervals), with the next five runs and the last run. Operators pause, resume or run one now. The schedules are fired by **worker processes** (`joobqui-selfhosted --worker`), not by the web process; see [Schedules](#schedules-1) below.

### Workflow search, schedules and lifecycle

The API (`/api/v1`, see [`frontend/docs/api-contract.md`](frontend/docs/api-contract.md)) also exposes: **search attributes** (typed values on a run, registered by name; `GET /workflows?eq=customer:acme&range=total:100..`), **workflow schedules** (`/workflow-schedules`: cron or interval starts of a workflow with overlap policy, catch-up, trigger and backfill; not the JoobQ `schedulers:` above), **continue-as-new chains**, **replay** of a run against the deployed definition, **migration** of an open run onto new code, and **updates** (a validated request into a running workflow that returns an answer), **worker build ids** (`/workflow-builds`: the compatibility sets with their workers and backlog, promoting a build for new runs, retiring one, moving runs between builds), **cancellation scopes** (the scopes and each step's scope in a run's detail, and cancelling one scope while the rest goes on) and the **history archive** (`/workflow-archive`, with `JOOBQUI_WORKFLOW_ARCHIVE_DIR`: retention exports finished runs before it deletes them). Operators trigger, pause and resume schedules, send updates, cancel scopes and replay archived runs; admins create, change and delete schedules, register attribute names, and promote, retire and re-pin builds. Workflow schedules fire only in a JoobQ Pro workflow worker or, with `JOOBQUI_WORKFLOW_SCHEDULER=true`, in the web process; see [`OPERATIONS.md`](OPERATIONS.md).

### 🧩 Polyglot SDKs

Nine generated SDKs in `sdks/` (Python, TypeScript, Ruby, Go, Rust, Java, PHP, .NET, Elixir) produce and run work through the
server's SDK gateway (`/api/v1/sdk/*`, `Authorization: Bearer $JOOBQUI_SDK_TOKEN`), with no Redis credentials of their own.
A worker runs inside your application, booted as for a web request and started in a process of its own; a handler reads
the producer's request context from `ctx.context` (`ec.Meta` in Go).

- **Core**: jobs (`enqueue`, and `enqueue_many` for up to 500 in one call) with delays, retries, unique keys, sealed
  fields, lifetimes and timeouts; code-declared schedules; worker middleware
- **Pro**: workflows written in the SDKs and conducted by the JoobQ Pro engine (steps, signals, timers, queries, children,
  continue-as-new, scopes, updates, change gates), client reads of a run, `rate_limit`, and batches with completion
  callbacks (`create_batch`, `get_batch`)

The contract every SDK implements is `templates/sdks/CONTRACT.md`; the SDKs are generated from `templates/sdks/` and
published by `.github/workflows/sdks-publish.yml`. Guides: https://www.joobq.io/docs/workers/ and
https://www.joobq.io/docs/develop/batches.

### 🔔 Alerts and notification channels

The Alerts page shows firing alerts, rules and their history. Operators create, disable and delete rules (on queue size, error rate, throughput, running workers and the like) and acknowledge alerts. Admins add channels: email, Slack, PagerDuty or a webhook (JSON, signed with HMAC-SHA-256 when a secret is set). Webhook and Slack addresses are checked before every call: https only, and nothing that resolves to a private, loopback or link-local address. See [`OPERATIONS.md`](OPERATIONS.md) for the details and for what happens with several instances.

### 🔐 Security

- **Accounts**: Sign in with your email and password (accounts live in PostgreSQL, passwords are bcrypt hashed). New accounts come from the command line, from the console's sign-up page where `JOOBQUI_SIGNUP` allows it, or through single sign-on
- **Roles**: `viewer` reads, `operator` also changes queues, jobs, dead letters, workflows, schedules and alert rules, `admin` also manages accounts, API tokens and notification channels and reads the audit log (table below)
- **Sessions**: Encrypted, signed cookies valid for `JOOBQUI_SESSION_TTL_MINUTES` after sign-in (one hour by default, 5 minutes to 24 hours; no idle timeout); signing out, a password change or reset, a role change, a deactivation or an erasure revokes the sessions on the server (the revocation is kept in Redis); a password reset, a second-factor reset and the linking of an account to single sign-on also revoke the API tokens the account made
- **Throttling**: Failed sign-ins (per user and client), sign-up, password-reset and confirmation requests, second-factor guesses and single sign-on starts are rate limited; the counts are kept in Redis, so every instance shares them
- **API tokens**: Bearer tokens for scripts, in two kinds. Admins create them in the console (Access page): the token is shown once, only its SHA-256 hash is stored, it has a role and an optional expiry, and revoking it takes effect at once. Tokens from `JOOBQUI_API_TOKENS` (SHA-256 hashes, optionally `hash:role`) belong to no account and cannot create tokens or change users unless `JOOBQUI_ALLOW_ENV_TOKEN_ADMIN=true` and the token is an admin one
- **Audit log**: Every state-changing call, sign-in, sign-out and sign-up is recorded (who, role, client address, what, outcome, request id; never bodies or secrets); critical changes write an intent row first and are refused if it cannot be written. Admins search it on the Audit page and export up to 10,000 events as CSV or JSON. `JOOBQUI_AUDIT_RETENTION_DAYS` (365) says how long it is kept
- **Two-factor authentication (TOTP)**: Any account can turn it on from the Security page (QR code drawn in the browser, ten recovery codes shown once). `JOOBQUI_MFA_REQUIRED_ROLES` makes roles such as `admin` enrol at their next sign-in. A lost phone is fixed by an admin's Reset 2FA or `accounts:mfa:reset`
- **Single sign-on (OpenID Connect)**: Authorization code with PKCE; the provider's groups decide the role (`JOOBQUI_OIDC_ROLE_MAP`); see [Single sign-on](#single-sign-on-openid-connect)
- **Account recovery**: "Forgot password" mails a 30-minute single-use link; optional email confirmation of new accounts (`JOOBQUI_REQUIRE_EMAIL_VERIFICATION`; the link asks for the password chosen at sign-up, so someone who signed up with another person's address cannot be activated by that person following it). Both need SMTP and `JOOBQUI_PUBLIC_URL`
- **Data governance**: Erase an account (`accounts:erase`, or `POST /api/v1/users/:id/erase`) or export what is held about it (`GET /api/v1/users/:id/export`); dead letters and finished workflows can expire (`JOOBQUI_DLQ_RETENTION_DAYS`, `JOOBQUI_WORKFLOW_RETENTION_DAYS`); job classes can seal chosen fields at rest with `JOOBQUI_PAYLOAD_KEY` (see "What this is not" below)

The full list of API calls, roles and error codes is in [`frontend/docs/api-contract.md`](frontend/docs/api-contract.md). How to deploy, scale, manage and troubleshoot a self-hosted server and its workers is in the documentation at https://www.joobq.io/docs/ (source: `docs/site/operate/`, `docs/site/workers/`, `docs/site/troubleshooting/`); [`OPERATIONS.md`](OPERATIONS.md) is the maintainers' runbook behind it.

### What each role can do

| Role | Can |
|---|---|
| `viewer` | Read everything the console shows: overview, queues, jobs and their payloads (masked), dead letters, workers, workflows, schedules, alerts; the exports; `/metrics`; manage their own two-factor authentication |
| `operator` | Everything a viewer can, plus: pause/resume/clear/resize queues; retry or delete jobs; re-drive or purge dead letters; start (also on a chosen worker build), signal, cancel, terminate, retry and re-drive workflows (also in bulk); cancel one cancellation scope of a run; replay an archived run; pause, resume and run schedules; create, disable and delete alert rules; acknowledge alerts |
| `admin` | Everything an operator can, plus: list, re-role, activate/deactivate, erase and export accounts, reset another account's second factor; create and revoke API tokens; promote, retire and re-pin worker builds; manage notification channels (reads included); read and export the audit log |

A route that names no role needs `viewer` for a `GET` and `operator` for anything else that changes state. A new account made by sign-up is a viewer. The first account made by `accounts:create` is an admin; later ones are operators unless `--role` says otherwise.

---

## 🚀 Getting Started

### Prerequisites

- Crystal 1.22.2.
- PostgreSQL on localhost:5432 and Redis tools.
- Node 20.19+ or 22.12+, pnpm, Python 3 and OpenSSL.

```sh
shards install
(cd frontend && pnpm install --frozen-lockfile)
script/dev
```

Open **https://localhost:4443/ui/**. The launcher builds SaaS, the private API,
and the workers, provisions the local account/environment, and prints the
password-file location. Use `script/dev --build` after source changes.
See [local development](docs/local-development.md) for data, TLS and test details.

For deployment, follow [control-plane operations](docs/control-plane/control-plane-operations.md)
for the portal and [Docker Deployment](#docker-deployment) for the self-hosted server. `shards build` makes the two
binaries of `shard.yml`: `bin/joobqui-control-plane` (from `src/control.cr`) and `bin/joobqui-selfhosted` (from
`src/self_hosted.cr`), whose queue workers run as `bin/joobqui-selfhosted --worker`.

The sections below document the retained operational runtime and compatibility
console. Apply their Redis/worker/archive/notification settings to the private
service. Their local account/OAuth/MFA commands and `/api/v1` examples are for
legacy standalone deployments; SaaS identity and scoped URLs replace those in
the main console.

---

## 📖 Usage

### Configuration

Server settings come from environment variables ([table below](#environment-variables), and `.env.example`). JoobQ's own settings (queues, middlewares, Redis pool, pipeline, schedulers) are loaded from `config/joobq.production.yml` when `CRYSTAL_ENV=production`; see [`config/README.md`](config/README.md). The Redis password is not in that file: set `REDIS_PASS` when your Redis needs one (it overrides the file).

### Running in Development

Run `script/dev` and open <https://localhost:4443/ui/>. See
[local development](docs/local-development.md) for the single-console setup.
For the UI-only synthetic demo, run `cd frontend && pnpm dev` and visit `/?demo=1`.

### Running in Production

```bash
shards build joobqui-selfhosted --release
./bin/joobqui-selfhosted            # the web process
./bin/joobqui-selfhosted --worker   # one or more worker processes, with the same environment
```

The Docker build also passes `--static`.

### Docker Deployment

The self-hosted product is the image built from `Dockerfile.selfhosted` (published as
`ghcr.io/azutoolkit/joobqui-selfhosted`: CI's `publish-selfhosted-image` job pushes `:latest`, `:master` and
`:sha-<12 characters>` after every green master build, and `release-image.yml` pushes `:vX.Y.Z` for a `v*` tag). It needs nothing but a volume at `/data`: started without configuration, it
prints a one-time setup code in its log and serves a setup page that connects its licence (**Sign in with JoobQ**), asks
for Redis and PostgreSQL, generates its own secrets (`SESSION_SECRET`, `JOOBQUI_SECRETS_KEY`, `JOOBQUI_PAYLOAD_KEYS`),
keeps everything encrypted on the volume and restarts into the console. Everything else is set on the console's Settings
page; an environment variable still wins over a saved value. The image runs `./joobqui-selfhosted` (also `./joobqui`) as
UID 10001 in `/app`, sets `TZ=UTC` and `CRYSTAL_ENV=production`, listens on `PORT` (4000), and its health check
(`/joobq/health/check`) passes in setup mode too. For an orchestrator, `GET /healthz` says the process is up and `GET /readyz` says Redis, PostgreSQL and the migrations are ready; both are public.

```bash
# Build (no token or build secret is needed)
docker build -f Dockerfile.selfhosted -t joobqui-selfhosted .

# Run it alone (bring your own Redis and PostgreSQL; the setup page asks for them)
docker run -d -p 4000:4000 -v joobqui-data:/data joobqui-selfhosted

# Or with its own PostgreSQL and Redis: the only input is the database password
echo "POSTGRES_PASSWORD=$(openssl rand -hex 24)" > deploy/.env
docker compose -f deploy/selfhosted.compose.yml --env-file deploy/.env up -d
docker compose -f deploy/selfhosted.compose.yml --env-file deploy/.env logs app   # the setup code
```

`deploy/selfhosted.compose.yml` starts PostgreSQL and Redis on an internal network and offers them to the setup page
(`JOOBQUI_SETUP_SUGGEST_REDIS_URL`, `JOOBQUI_SETUP_SUGGEST_DATABASE_URL`, without a password); profiles add Caddy for
HTTPS (`https`), an example SDK worker (`worker`) and a Crystal `--worker` that joined by token (`join-worker`).
`deploy/selfhosted.env.example` lists every optional override. The walkthrough is
[docs/how-to/deploy-licensed-self-hosted.md](docs/how-to/deploy-licensed-self-hosted.md); backups and secret rotation are
in [OPERATIONS.md](OPERATIONS.md).

Members of the organization the server is connected to sign in with **Sign in with JoobQ**. Local accounts work beside
it; sign-up is closed by default, and the first account made from the command line is an admin:

```bash
docker compose -f deploy/selfhosted.compose.yml --env-file deploy/.env exec app ./joobqui accounts:create you@example.com yourname
```

The SaaS control plane has its own image (`Dockerfile`, `joobqui-control-plane serve`) and configuration:
[docs/control-plane/deployment.md](docs/control-plane/deployment.md).

### Fly.io Deployment

JoobQUI includes a `fly.toml` (app `joobqui`, region `ewr`, one `web` process on port 8080, `CRYSTAL_ENV=production`, an HTTP check on `GET /joobq/health/check`):

```bash
# Login to Fly.io
fly auth login

# Secrets are not in the file
fly secrets set SESSION_SECRET=$(openssl rand -hex 32) JOOBQUI_SECRETS_KEY=$(openssl rand -hex 32) DATABASE_URL=... REDIS_PASS=...

# Deploy
fly deploy
```

`fly.toml` defines a `web` and a `worker` process (`./joobqui --worker`, which runs queue jobs and the YAML schedules; it is a second, billed machine: `fly scale count web=1 worker=1`). It sets no `JOOBQUI_PUBLIC_URL` or `SMTP_HOST`, so password-reset mail cannot be sent until you set them (see OPERATIONS.md, "Mail on Fly").

The first account has to be made from inside a running machine (`./joobqui accounts:create EMAIL USERNAME`, with the app's environment), unless you deploy with `JOOBQUI_SIGNUP` set to `open` or `invite`.

Fly's proxy sits in front of the app, so for the sign-up and sign-in limits to count real clients, set `JOOBQUI_CLIENT_IP_HEADER=Fly-Client-IP`. `fly.toml` sets it.

---

## 🧭 Operator console and API

The console (`frontend/`, pages below) covers queues, jobs, dead letters, workers, schedules, alerts and durable
JoobQ Pro workflows: a live workflow graph, event history with time
travel, and operator actions. It talks to a JSON + WebSocket API at `/api/v1`, defined in
[`frontend/docs/api-contract.md`](frontend/docs/api-contract.md).

| Page | Path (under `/ui`) | Needs |
|---|---|---|
| Overview, Workflows, Queues, Jobs (and a job page), Dead letters, Workers, Alerts, Schedules, Security, Settings | `/`, `/workflows`, `/queues`, `/jobs`, `/dlq`, `/workers`, `/alerts`, `/schedules`, `/security`, `/settings` | viewer (changing things needs operator; the controls are disabled for viewers) |
| Access (accounts and API tokens), Audit | `/access`, `/audit` | admin |
| Sign in, Create account, Forgot password, Reset password, Confirm email | `/login`, `/signup`, `/forgot`, `/reset`, `/verify` | nobody (public) |

The Alerts page's Channels tab is for admins. The sign-in page offers "Sign in with …" when single sign-on is configured and asks for the code when the account has two-factor authentication.

```bash
# Scripts can use bearer tokens; the server stores only their SHA-256 hashes
echo -n "$TOKEN" | shasum -a 256 | cut -d" " -f1        # put the hash in JOOBQUI_API_TOKENS (comma-separated, HASH or HASH:viewer|operator|admin)
curl -H "Authorization: Bearer $TOKEN" http://localhost:8080/api/v1/queues
# or create a token in the console (Access page): it is shown once, has a role and an expiry
```

**OpenAPI.** `GET /api/v1/openapi.json` (no sign-in) is the OpenAPI 3.1 description of every route, generated from the router, with the role each needs (`x-required-role`). For a typed client without adding a dependency: `npx openapi-typescript http://localhost:8080/api/v1/openapi.json -o api.d.ts`.

**Sign-up.** Who may create an account through the API is set by `JOOBQUI_SIGNUP`:

- `closed` (the default, and what any other value means): `POST /api/v1/accounts` answers `403 sign_up_closed`. Accounts are made from the command line
- `invite`: the request must carry an `invite` code (`403 invite_required` otherwise). A code works once and expires (7 days by default); Redis keeps only a hash of it, and a code whose sign-up is refused is given back with the lifetime it had left. An administrator makes one with `./bin/joobqui-selfhosted invites:create [DAYS] [--role ROLE]`; the account made with it gets that role (viewer by default)
- `open`: anyone may sign up, as a viewer

`GET /api/v1/capabilities` reports the setting as `sign_up`, and the console shows its sign-up link and form accordingly.

`POST /api/v1/accounts` with `{email, username, password}` (plus `invite` in `invite` mode) needs no sign-in, but does need the
`X-Requested-With: joobqui` header. It answers `201 {user, verification_required}`, or `422` with the reasons in
`message`. Where sign-up is not closed, every client may make at most 10 attempts in 10 minutes (`429 rate_limited` after that; the count is shared by all instances through Redis, and the check and the count are one step). Behind a reverse proxy, set `JOOBQUI_CLIENT_IP_HEADER`, or every visitor counts as one client. Emails are stored trimmed and
lower-cased, and sign-in is by email: `POST /api/v1/session` with `{user, password}`, where `user` is the email. A password needs 8 or more characters (at most 72 bytes, bcrypt's limit; a longer one is a `422`) with upper and lower case letters, a digit and a
special character (one of `!@#$%^&*()_+-=[]{}|;:,.<>?`); a username is 3 to 30 letters, digits or underscores. New accounts are active, unless `JOOBQUI_REQUIRE_EMAIL_VERIFICATION` is on and the sign-up was open: then the account waits for the mailed link.

**Command-line tasks.** `bin/joobqui-selfhosted` runs one task instead of the server when its first argument names one (they read the same configuration as the server, from the `/data` bootstrap file or its environment, need its PostgreSQL and Redis, apply pending migrations first, work whatever `JOOBQUI_SIGNUP` says, and are recorded in the audit log as `cli:<operating system user>`):

```bash
./bin/joobqui-selfhosted accounts:create EMAIL USERNAME [--role ROLE]   # password from JOOBQUI_ACCOUNT_PASSWORD, or asked for twice (no echo); the first account is an admin, later ones operators unless --role
./bin/joobqui-selfhosted accounts:role EMAIL ROLE                       # change a role (viewer, operator, admin); ends the account's sessions
./bin/joobqui-selfhosted accounts:erase EMAIL --yes                     # erase an account for good (--yes is required); refuses the last active admin
./bin/joobqui-selfhosted accounts:mfa:reset EMAIL                       # remove an account's two-factor authentication (lost phone), end its sessions and revoke its tokens
./bin/joobqui-selfhosted invites:create [DAYS] [--role ROLE]            # a one-use sign-up invite code, 1 to 365 days (default 7), for ROLE (default viewer)
./bin/joobqui-selfhosted keyspace:migrate --dry-run                     # moves a Redis from before JoobQ 0.8 to joobq:v1: (stop the server, SDK workers and JoobQ workers first); then without --dry-run, with --all-found or --queue NAME (repeatable), or --leave-unnamed to leave lists nobody named (without one of the three, such lists stop the run with exit 1); --ignore-leases when SDK workers are gone
```

Any first argument shaped like `task:name` that is not one of these is refused with the usage and exit status 1; it does not start the server.

**Redirects.** `GET /` redirects (302) to `/ui/` and `GET /accounts/new` to `/ui/signup`. A signed-out visitor of any other path
outside the public ones (`/`, `/accounts/new`, `/joobq/health/check*`, `/healthz`, `/readyz`, `/metrics`, `/api/v1/*`, `/ui/*`) is sent to `/ui/login?redirect_to=<path>`. (`/metrics` and `/api/v1` answer `401` themselves.)

`script/e2e` runs the whole stack under a real browser ([`frontend/docs/e2e.md`](frontend/docs/e2e.md)); `frontend/README.md` covers
the console's own development and mock mode.

### Schedules

Schedules are defined in `config/joobq.production.yml`, under `joobq:` (a job class named there must be registered in `src/initializers/joobq.cr` with `JoobQUI::Schedules::JobTypes.register`, next to `QueueFactory.register_job_type`; `EmailJob`, `FailJob` and `TestJob` are):

```yaml
joobq:
  schedulers:
    - timezone: "Europe/Madrid"
      cron_jobs:
        - pattern: "0 8 * * 1-5"
          job: "EmailJob"
          args: {queue: "email", email: "ops@example.com"}
      recurring_jobs:
        - interval: "90 seconds"
          job: "TestJob"
```

Worker processes (`joobqui-selfhosted --worker`) fire them: each worker runs a fiber per schedule, and the first to claim a tick in Redis enqueues it, so more workers never double a job. The web process runs the same runner and lists them. Pausing is kept in Redis and skips ticks (they are not made up on resume). A cron pattern is read as wall-clock time in the schedule's zone; at a daylight-saving change a time that does not exist fires shifted forward by the gap, and a time that happens twice fires once, except that a pattern whose hour field is `*` or `*/1` (`*/30 * * * *`) is read as elapsed time and fires at both. Intervals fire on multiples of the interval since the Unix epoch. A schedule that cannot run (bad pattern, unknown zone or class, unknown argument names) is still listed, with the problem.

### Single sign-on (OpenID Connect)

Set `JOOBQUI_OIDC_ISSUER`, `JOOBQUI_OIDC_CLIENT_ID`, `JOOBQUI_OIDC_CLIENT_SECRET` and `JOOBQUI_PUBLIC_URL` (all four, or the server stops with a message naming the missing one) and register `JOOBQUI_PUBLIC_URL/api/v1/auth/oidc/callback` as the redirect URI at the provider. The provider's ID token must be signed RS256 or ES256 and carry a true `email_verified`.

- **Roles** come from the groups claim (`JOOBQUI_OIDC_GROUPS_CLAIM`, default `groups`) through `JOOBQUI_OIDC_ROLE_MAP`, for example `admins=admin,ops=operator,*=viewer`: the highest role of the groups wins, `*` is everyone else, and with no match and no `*` the person is refused. The role is re-read at every sign-in and changes the account's role (its sessions end), except when an admin set the role by hand (it is then locked) or the ID token has no groups claim
- **First sign-in**: a new account is made (`JOOBQUI_OIDC_AUTO_CREATE`, on by default). An existing account with the same email is **not** taken over unless `JOOBQUI_OIDC_LINK_BY_EMAIL=true`; turn that on only for a provider that verifies addresses and that you trust, because whoever controls that address there then becomes that account. Even then the account's own address must have been confirmed, and the link replaces its password, drops its second factor and revokes its tokens and sessions
- **Only mode**: `JOOBQUI_OIDC_ONLY=true` closes password sign-in to everyone but admins (the way back in when the provider is down)
- `JOOBQUI_OIDC_ALLOWED_DOMAINS` limits email domains; `JOOBQUI_OIDC_NAME` is the button's label; `JOOBQUI_OIDC_SCOPES` must include `openid`
- Two-factor authentication: single sign-on skips the local code step; a role in `JOOBQUI_MFA_REQUIRED_ROLES` must still enrol a local factor unless `JOOBQUI_MFA_SSO_EXEMPT=true`

### Metrics

`GET /metrics` is Prometheus text format; it needs a bearer token or session with at least the `viewer` role (anyone else gets a bare 401). Give Prometheus a viewer token (created on the Access page, or `HASH:viewer` in `JOOBQUI_API_TOKENS`):

```yaml
scrape_configs:
  - job_name: joobqui
    metrics_path: /metrics
    scheme: https
    authorization: { type: Bearer, credentials: jq_… }
    static_configs: [{ targets: ["queues.example.com"] }]
```

Series: `joobqui_queue_size|processing|dead|paused|concurrency{queue}`, `joobqui_jobs_processed_total{queue}`, `joobqui_job_duration_seconds{queue}`, `joobqui_workers_registered`, `joobqui_leader{role}`, `joobqui_workflows{status}`, `joobqui_workflow_archived_total` and `joobqui_workflow_archive_failures` (only with an archive), `joobqui_api_requests_total`, `joobqui_api_request_duration_seconds`, `joobqui_metrics_truncated`, `joobqui_build_info`, `joobqui_process_start_time_seconds`. At most 200 queues are listed per scrape. The request counters are per instance.

### Payload encryption (what it is and is not)

A job class can declare chosen properties encrypted with JoobQ's `encrypted_property` (example `src/jobs/sealed_email_job.cr`, with its queue `sealed_email` commented out in `config/joobq.production.yml`): they are stored in Redis as AES-256-GCM text under the keys of `JOOBQUI_PAYLOAD_KEYS` (`id:key,id2:key2`; the first seals, all open; `JOOBQUI_PAYLOAD_KEY` is still read) and read back in plain text by the worker. A worker refuses to start a queue of such a class without a key. This protects those fields **at rest** in Redis, backups, dead letters and the console, which shows `[encrypted]`. It is **not** encryption of jobs in general, it does not protect a job while it runs or what your code logs, and it does not hide how long a value is. Renaming the class or the field makes existing values unreadable. To rotate, add the new key first and drop the old one when no job sealed with it can still exist.

---

## 🏗️ Architecture

JoobQUI is built with:

- **[Crystal](https://crystal-lang.org/)**: High-performance, type-safe language
- **[Azu Framework](https://azutoolkit.com/)**: Web framework: the HTTP server, the router for the two redirects, and the handler pipeline
- **[CQL](https://github.com/azutoolkit/cql)**: Type-safe ORM for Crystal (the `accounts` table; the other tables are written with SQL)
- **[JoobQ](https://github.com/azutoolkit/joobq)**, with JoobQ Pro (`require "joobq/pro"`, part of the same shard): Job queues, workers and durable workflows
- **[Nuxt](https://nuxt.com/)** console in `frontend/`: Vue, Pinia, Tailwind, built with `nuxt generate` into static files
- **WebSockets**: `GET /api/v1/stream`, the live feed
- **Redis** (6.2 or newer: JoobQ 0.7 claims jobs with `BLMOVE`/`LMOVE`): Job storage, the event stream, session revocations, throttles, invites, schedule state, leader leases
- **PostgreSQL**: Accounts, API tokens, the audit log, notification channels, and the applied migrations (`cql_schema_migrations`)

A request goes through (see `src/handlers/stack.cr`): error rescue, request logging, security headers, the static console (`/ui/`), the session loader, the sign-in check, `/metrics`, the `/api/v1` handler, `JoobQGuard`, which answers `404` to everything under `/joobq/` except `GET` and `HEAD /joobq/health/check`, and JoobQ's own handler behind it (reached only by that health check); what is left reaches the Azu router, which has only the two redirects. An unknown path gets an error response; Azu renders `public/templates/error.html` (path set in `src/joobqui.cr`, relative to the working directory) for callers that accept HTML.

Several web instances can run behind a load balancer: sessions are cookies, and everything else shared is in Redis and PostgreSQL. Two jobs run on one instance only, chosen by a lease in Redis: sending alert notifications and purging the audit log (an orderly shutdown gives the leases back at once). Alert state and the telemetry history are per instance. Details in [`OPERATIONS.md`](OPERATIONS.md).

---

## 🛠️ Development

### Project Structure

```
joobqui/
├── src/
│   ├── joobqui.cr  app.cr  self_hosted.cr  control.cr  demo_worker.cr
│   ├── initializers/       # api, authly, azu, boot, boot_checks, control_plane, cookies, database, joobq, payload_keys, secret_check, session, shutdown, redis/{config,store}
│   ├── db/                 # CQL schema.cr, control_plane_schema.cr, identity_schema.cr, migrations/ (plus migrations/control_plane/)
│   ├── models/             # AccountRecord, AuditEventRecord, MfaRecoveryCodeRecord, NotificationChannelRecord, TokenRecord, UserSession, control_plane/
│   ├── requests/           # NoInput, Api::Contract, api/ (*_requests.cr), control_plane/ (*_requests.cr)
│   ├── responses/          # Api::Json(T), Api::Request & Api::Redirect, api/ (*views.cr), control_plane/ (json_response.cr)
│   ├── endpoints/          # web/ (main, account), api/ (/api/v1 endpoints), control_plane/ (SaaS control-plane endpoints)
│   ├── channels/           # stream_channel.cr (StreamChannel < Azu::Channel)
│   ├── handlers/           # stack, session_handlers, joobq_guard, static_ui_handler, licensed_gate, api/, control_plane/
│   ├── services/           # Accounts, sessions, recovery, directory, governance, audit, mail, api.cr & api/, bootstrap/ (setup page), settings/, control_plane/, identity/, licensing/, schedules.cr & schedules/, joobqui/
│   ├── jobs/               # Job definitions (email_job, fail_job, sealed_email_job, test_job)
│   ├── workflows/          # smoke_test.cr and demo/ (ledger_close, order_fulfilment)
│   ├── cli/                # self_hosted_cli.cr and control_plane_cli.cr
│   └── utils/              # AccountTokens, BoundedTtlCache, Lease (leaders), SessionRevocations
├── frontend/               # The Nuxt console (see frontend/README.md)
├── config/                 # JoobQ YAML configuration (joobq.production.yml)
├── public/                 # templates/error.html (Azu's error page); the Docker image adds public/ui (the built console)
├── script/e2e              # The end to end run against the real stack
├── OPERATIONS.md           # Runbook: backup, recovery, secrets, retention, incidents, leases, metrics
└── spec/                   # Crystal specs
```

### Running Tests

The Crystal specs **flush the Redis database they use**, so the ones that touch Redis only run when `JOOBQ_ENV=test` is set (without it they are marked pending). Loading the app also needs `DATABASE_URL` and `SESSION_SECRET`, and several specs create the tables (and apply the migrations) in that database. Point them at a throwaway Redis and a throwaway database, never one you care about:

```bash
export JOOBQ_ENV=test
export REDIS_HOST=localhost REDIS_PORT=6391                     # a Redis meant for tests
export DATABASE_URL=postgres://postgres@localhost:5432/joobqui_test
export SESSION_SECRET=spec-only-secret-0123456789abcdef0123456789abcdef
export CONTROL_TEST_DATABASE_URL=postgres://postgres@localhost:5432/control_test   # the control-plane and identity specs
# One binary for the whole suite needs more memory than a CI runner has: CI compiles four, one after the other
crystal spec --no-debug --threads 2 spec/api/[a-l]*_spec.cr
crystal spec --no-debug --threads 2 spec/api/[m-z]*_spec.cr spec/golden
crystal spec --no-debug --threads 2 spec/control_plane spec/identity spec/db
crystal spec --no-debug --threads 2 spec/*_spec.cr spec/bootstrap spec/crypto spec/e2e spec/handlers spec/schedules spec/services spec/settings spec/utils spec/workflows
```

A new spec directory must be added to one of the four lines (in `.github/workflows/ci.yml` too), or CI never runs it.

On macOS, four examples in `spec/api/static_ui_spec.cr` fail because the temp directory is a symlink; run with `TMPDIR=/private/tmp` to avoid it.

`.github/workflows/ci.yml` sets this up with service containers (one job, once with `CRYSTAL_WORKERS=1` and once with `4`), runs `crystal tool format --check src spec`, the four spec runs and the settings start-order smoke (`spec/settings/boot_smoke_spec.cr`, a step of its own), and also runs the console checks (`pnpm typecheck`, `pnpm test`, `pnpm build`, `pnpm test:e2e` in `frontend/`), the real stack (`script/e2e`), the SDK conformance suite (`sdk:generate` must leave `sdks/` unchanged, then `script/sdk-conformance`), the Docker build, and on master the publish of the self-hosted image. CI runs on pushes to master and by hand, never on pull requests, and only the jobs the push's git diff calls for (the `plan` job classifies it: documentation-only pushes start nothing here, a console-only push runs the console, the real stack and the images, an SDK-only push runs the SDK conformance suite). The control plane's checks (migrations, OpenAPI, TLS Redis, identity) are the `foundation` job of the same workflow. The documentation site's gates run in `.github/workflows/docs.yml` (`script/docs-check` runs them by hand).

`script/e2e` builds everything and drives the built console in a real browser against a real joobqui, Redis, Postgres and a workflow worker. It starts its own Redis (port 6390 by default) and refuses to run against one that is not empty; see [`frontend/docs/e2e.md`](frontend/docs/e2e.md).

### Code Quality

```bash
# Run Crystal formatter
crystal tool format
```

### Contributing

This repository is private and its code is proprietary, so it takes no outside pull requests. Customers report a
problem or ask for a change at support@joobq.io; the SDKs are MIT and public at
[azutoolkit/joobq-sdks](https://github.com/azutoolkit/joobq-sdks), where issues are open.

For people with access, a change:

1. Starts from a branch of `master`
2. Has tests, and passes the four spec runs above (with their environment)
3. Is formatted (`crystal tool format`)
4. Goes in as a pull request; the portal deploys only after CI passes on `master`

A pull request:

- Includes tests for new functionality
- Updates documentation as needed (`frontend/docs/api-contract.md` for a changed route; `.env.example`, this file and `CLAUDE.md` for a new variable)
- Follows the conventions in `CLAUDE.md`: a role and an OpenAPI summary on every route, audit every state change, a migration for every change to an existing table
- Includes a clear description of changes

---

## 📝 API Integration

JoobQUI exposes a JSON + WebSocket API under `/api/v1` (capabilities, session, accounts, password reset, two-factor, single sign-on, workflows, queues, jobs, dead letters, workers, schedules, alerts, notification channels, telemetry, exports, users, tokens, audit, live stream, OpenAPI). The calls, payloads, roles and error codes are in [`frontend/docs/api-contract.md`](frontend/docs/api-contract.md). Account management (creating or revoking tokens, changing, erasing or resetting users, alert channels) needs a signed-in console session: a stored API token, even an admin's, gets `403 session_required`. `GET /jobs/:jid` is limited to 60 lookups a minute per client. Argument names that look like secrets are masked everywhere jobs are shown, by substring (an argument named `author` is masked, because it contains `auth`).

The JoobQ library's own REST endpoints under `/joobq/` are not served: they bypassed the audit trail, the check of the account's current standing and the redaction of payloads, and the console does not use them. Every path under `/joobq` answers `404` except `GET` and `HEAD /joobq/health/check`, which is public (Fly checks it). What the console and scripts need is under `/api/v1`.

---

## 🔧 Configuration Options

### Session Configuration

Sessions are encrypted, signed cookies (`src/initializers/session.cr`, excerpt):

```crystal
Session.configure do |c|
  c.timeout = JoobQUI.session_timeout   # JOOBQUI_SESSION_TTL_MINUTES, 60 minutes by default, 5 to 1440
  c.secret = ENV["SESSION_SECRET"]
  c.session_key = "joobqui.session"
end
```

Signing out records the session in Redis (`joobqui:revoked:<session id>`), so a copied cookie stops working. `JOOBQUI_SESSION_IDLE` (an idle timeout) is not supported and is ignored with a warning: the live stream keeps the expiry it saw when it opened.

### JoobQ Configuration

Queues come from `config/joobq.production.yml`, and each queue's `job_class` must be registered in `src/initializers/joobq.cr` (`EmailJob`, `FailJob` and `TestJob`, defined in `src/jobs/`). See [`config/README.md`](config/README.md).

### Redis Options

`REDIS_URL` (`redis://[user:password@]host[:port][/db]`, `rediss://` for TLS, `unix:///path.sock[?db=N]`), `REDIS_USER` (ACL user), `REDIS_TLS`, `REDIS_TLS_VERIFY` and `REDIS_CA_FILE` are supported. TLS checks the certificate chain and that the certificate was issued for the host you connect to (a DNS or IP address entry of its subject alternative names; an IP-literal host needs an IP entry). No server name (SNI) is sent, and TLS below 1.2 is refused. `REDIS_CA_FILE` adds authorities to the system's; `REDIS_TLS_VERIFY=false` turns both checks off. Sentinel and Cluster are not supported. A bad value stops the start with a message that names the variable and never shows the value. Any `REDIS_URL` is applied to JoobQ's own store as well (JoobQUI installs a store for it and rebuilds JoobQ's delayed-job scheduler on it).

---

## 🚢 Deployment

### Environment Variables

**The self-hosted server requires none.** Its setup page saves the PostgreSQL and Redis connections and generates
`SESSION_SECRET` (and the secrets key and payload keys) on the data volume; every variable below is an optional override.
To manage them yourself instead (the setup page then does not ask for them):

```bash
DATABASE_URL=postgresql://user:pass@host:5432/dbname
SESSION_SECRET=your-long-random-secret       # production: at least 32 characters, not one repeated
```

The SaaS control plane (`joobqui-control-plane`, `src/control.cr`) is configured only from its environment: it requires
`DATABASE_URL` and the identity and key variables of [docs/control-plane/deployment.md](docs/control-plane/deployment.md)
(it has no sessions secret of this kind).

**Precedence and the Settings page.** On the self-hosted server an admin can change most of these in the console
(Settings, Server section): the connections and the public address are saved in the encrypted bootstrap file on the data
volume, the rest in PostgreSQL (the `settings` table, secrets sealed with `JOOBQUI_SECRETS_KEY`). A variable set in the
process environment always wins and is shown there as "set by environment" (locked); then the saved value; then the
default. Mail (`SMTP_*`), `JOOBQUI_CLIENT_IP_HEADER`, `JOOBQUI_SDK_TOKEN` and `JOOBQUI_ALLOW_ENV_TOKEN_ADMIN` apply
within seconds on every web instance; every other saved setting applies after a restart, which the page offers. The
catalogue of what the page edits is `src/services/settings/catalog.cr`.

Optional ones (every variable the code reads; `.env.example` has the same list with comments):

| Variable | Default | Description |
|----------|---------|-------------|
| `HOST` | `0.0.0.0` | Address the server binds to (use `127.0.0.1` for local only) |
| `PORT` | `4000` | HTTP port (`fly.toml` sets 8080) |
| `CRYSTAL_ENV` | `development` | `production` loads `config/joobq.production.yml` (any other value starts JoobQ with its defaults), adds HSTS, and turns on the `SESSION_SECRET` rules and the start-up checks |
| `REDIS_HOST`, `REDIS_PORT` | `localhost`, `6379` | Redis (override `config/joobq.production.yml`) |
| `REDIS_PASS` | none | Redis password (not in the YAML file) |
| `REDIS_URL`, `REDIS_USER`, `REDIS_TLS`, `REDIS_TLS_VERIFY`, `REDIS_CA_FILE` | none, none, `false`, `true`, none | Redis URL, ACL user, TLS, certificate check (chain and host name), CA file (see "Redis Options") |
| `REDIS_POOL_SIZE`, `REDIS_POOL_TIMEOUT` | the YAML file's values when it is loaded (`200`, `2.0` in `config/joobq.production.yml`); `500`, `2.0` otherwise | JoobQ's Redis pool (also when an extended Redis option installs JoobQUI's own store) |
| `JOOBQUI_DB_POOL_SIZE`, `JOOBQUI_DB_IDLE_POOL_SIZE`, `JOOBQUI_DB_CHECKOUT_TIMEOUT` | `20` (2 to 500), `10` (or the pool size when smaller), `5.0` seconds | PostgreSQL pool, added to `DATABASE_URL` as `max_pool_size`, `max_idle_pool_size`, `checkout_timeout` unless its query string already sets them (a value in the URL wins) |
| `JOOBQUI_BOOT_WAIT_SECONDS` | `60` (0 to 3600) | How long start-up retries while PostgreSQL or Redis does not answer, before it prints one line naming what failed and exits with status 1 |
| `JOOBQUI_SIGNUP` | `closed` | Who may sign up through the API: `open`, `invite` (needs an invite code) or `closed`; any other value is read as `closed` |
| `JOOBQUI_SIGNUP_POLICY` | `closed` | Control plane only: `open` lets customers create an organization at `POST /auth/signup` (needs Authly and SMTP; the account is unverified, with no licence, until the mailed link is followed); `closed` answers `403 sign_up_closed` |
| `JOOBQUI_CHECKOUT_MODE` | `open` | Control plane only: `closed` sells nothing yet (`POST /v1/licensing/checkout` answers `409 checkout_not_open`, the licensing status lists no plan and says `checkout_open: false`), while sign-up and the 14-day trial keep working. For the time before launch; any other value stops the start |
| `JOOBQUI_STRIPE_PRO_MONTHLY_PRICE`, `JOOBQUI_STRIPE_PRO_YEARLY_PRICE`, `JOOBQUI_STRIPE_ENTERPRISE_YEARLY_PRICE` | none | Control plane only: the Stripe price of each plan sold through Checkout (all prices distinct; at least one of these three is needed; a plan without one is not sold online). The Starter, Team, Enterprise and `JOOBQUI_STRIPE_SELF_HOSTED_PRICE` variables are no longer read |
| `JOOBQUI_STRIPE_PRO_EXTRA_DEPLOYMENT_MONTHLY_PRICE`, `JOOBQUI_STRIPE_PRO_EXTRA_DEPLOYMENT_YEARLY_PRICE` | none | Control plane only: the price of an extra Pro deployment, so a subscription carrying that item stays licensed. Each needs the Pro price of the same billing interval. Granted by hand with `platform:extra-deployments ORG N` (N 0 to 100, Pro, no commercial cap) |
| `JOOBQUI_STRIPE_LIVE_MODE` | `true` | Control plane only: must match the Stripe key's mode (`sk_`/`rk_live_` or `_test_`), or the control plane refuses to start |
| `JOOBQUI_STRIPE_HOSTED_DOMAIN` | none | Control plane only: the Stripe custom domain for Checkout and the customer portal (`pay.example.com`, a bare host name). Set it when the account has one: a checkout address on any host but `checkout.stripe.com`/`billing.stripe.com` and this one is refused (`503 billing_redirect_invalid`) |
| `JOOBQUI_STRIPE_TERMS_CONSENT` | `false` | Control plane only: `true` makes Checkout ask for the Terms of Service checkbox (`consent_collection[terms_of_service]=required`). Stripe refuses to create a session until the Terms and Privacy URLs are set in its Dashboard (Settings > Public details): set them first. Every session records the Terms version in its metadata either way |
| `JOOBQUI_BILLING_GRACE_DAYS` | `7` | Control plane only, 0 to 30: days a failed renewal keeps the licence active, counted from the unpaid period's start |
| `JOOBQUI_ACCOUNT_PASSWORD` | | The password for `accounts:create` (it asks for one when this is unset) |
| `JOOBQUI_CLIENT_IP_HEADER` | none | The header a trusted reverse proxy sets to the caller's address (`Fly-Client-IP` on Fly), used for the rate limits (the control plane's sign-up, login and recovery limits too). Without it every request behind a proxy counts as one client. Set it only when clients cannot forge the header. A header holding a list is believed only for `X-Forwarded-For` (see `JOOBQUI_TRUSTED_PROXIES`) |
| `JOOBQUI_TRUSTED_PROXIES` | 1 (1 to 10) | How many reverse proxies append to `X-Forwarded-For` when that is the client address header: the caller is the entry that many places from the right, never the first (the caller writes that one). Not used for a header that holds one address |
| `JOOBQUI_PUBLIC_URL` | none | How people reach the console (`https://queues.example.com`): the base of mailed links and of the single sign-on redirect URI |
| `JOOBQUI_REQUIRE_EMAIL_VERIFICATION` | `false` | `true`: open sign-ups stay inactive until the mailed link is followed; production refuses to start with it on unless mail is ready (`SMTP_HOST`, `SMTP_USERNAME`) and `JOOBQUI_PUBLIC_URL` is set |
| `JOOBQUI_SESSION_TTL_MINUTES` | `60` | Session lifetime from sign-in, 5 to 1440 (clamped); not a number: 60 |
| `JOOBQUI_UI_DIR` | `public/ui` | Where the built console is served from, under `/ui/` |
| `JOOBQUI_DATA_DIR` | `/data` | Where the setup wizard saves its encrypted settings (`joobqui.conf`: the connections, the generated secrets, the licence and the installation key that signs check-ins) and, without `JOOBQUI_BOOTSTRAP_KEY`, their key (`joobqui.key`). The self-hosted server starts the setup wizard when nothing is saved and nothing configures it, or whenever it has no licence yet |
| `JOOBQUI_SETUP_SUGGEST_REDIS_URL`, `JOOBQUI_SETUP_SUGGEST_DATABASE_URL` | none | Addresses the setup page prefills in its Redis and PostgreSQL fields (`deploy/selfhosted.compose.yml` names its own services). Sent to the page only after the setup code, without the URL's password, query or fragment, and not for a connection the environment sets; never saved unless the admin saves the form. The user part is shown as it is, so put no secret in them |
| `JOOBQUI_BOOTSTRAP_KEY` | generated | Key of the saved settings (base64, 32 bytes); keeps it off the data volume |
| `JOOBQUI_SETUP` | on | The setup page opens when the server has no licence yet (to connect it by device code, unless `JOOBQUI_ENROLLMENT_TOKEN` connected it) or when nothing is saved and neither `DATABASE_URL`, `REDIS_URL` nor `REDIS_HOST` is set; `off` skips it (a server without a licence then refuses to start) |
| `JOOBQUI_API_TOKENS` | none | Comma-separated SHA-256 hashes of bearer tokens for scripts, each optionally `:viewer`, `:operator` (the default) or `:admin` |
| `JOOBQUI_SDK_TOKEN` | none | Bearer token of the SDK gateway (`/api/v1/sdk/*`) that every SDK worker and producer sends; unset, the gateway answers `503 sdk_token_not_configured` (also `JOOBQUI_SDK_TOKEN_FILE`) |
| `JOOBQUI_SDK_MIN_VERSION` | none | The oldest SDK the gateway serves, `X.Y.Z`: a call whose `X-JoobQ-SDK: <lang>/<version>` names an older version gets `426 sdk_too_old`. Unset: no refusal (older SDKs are only logged); a call without the header is always served. Upgrade or drain the workers before raising it (a refused worker cannot complete or heartbeat its tasks, so they run again); raise it only on a minor release. Live (Settings → Security) |
| `JOOBQUI_DEPLOYMENT_NAME` | none | Self-hosted: the name the server proposes to the portal when it connects (there is no licence key variable: see [Get a licence and connect](docs/how-to/get-a-licence-and-connect.md)) |
| `JOOBQUI_ENROLLMENT_TOKEN` (`_FILE`) | none | Self-hosted, unattended installs: an enrollment token made on the portal's licensing page. A web process with no saved licence connects itself with it before starting (with `JOOBQUI_PUBLIC_URL`; with `DATABASE_URL` and `REDIS_*` too there is no wizard). A secret: single use by default (at most 10), 24 hours by default (at most 7 days), for your organization only; removed from the process environment once tried. Replicas must share the data volume. A token for any address only connects new servers. A token that fails stops the server (`JOOBQUI_SETUP=off`) or opens the setup page saying why |
| `JOOBQUI_URL`, `JOOBQUI_JOIN_TOKEN` (`_FILE`) | none | Self-hosted `--worker` started elsewhere: the server's https address (http only to the same host) and a join token made in Settings → Workers. Before anything else the worker fetches the Redis connection, the payload keys, the worker settings and the licence (never `SESSION_SECRET`, `JOOBQUI_SECRETS_KEY`, `DATABASE_URL` or the check-in secret) from `GET /api/v1/worker-join/config`, fills what its own environment leaves unset, and checks every minute: a new Pro key applies in place, another change restarts it, a revoked token stops it (exit 1). It needs no data volume and no database. The token gives Redis and payload-key access |
| `JOOBQUI_PORTAL_URL` | `https://app.joobq.io` | Self-hosted, development and CI builds only (a release build ignores it): the portal the server connects to and checks in with |
| `JOOBQUI_LICENSE_PUBLIC_KEYS`, `JOOBQUI_LICENSE_PUBLIC_KEYS_FILE` | none (see note) | Development, test and CI builds only: JSON `{kid => PEM}` replacing the licence verification keys compiled into the binary (`Licensing::TrustedKeys::BAKED`). **A release build (`--release`, the shipped image) ignores it**, so a deployment cannot choose its own trust root and sign its own licence; it warns at start when set |
| `JOOBQUI_LICENSE_DEV_BYPASS` | `false` | Local development only: skip the licence check. The escape hatch exists only in a binary built with `-Ddev_bypass`; the shipped release image ignores this variable entirely |
| `JOOBQUI_ALLOW_ENV_TOKEN_ADMIN` | `false` | `true`: an admin token from `JOOBQUI_API_TOKENS` may create tokens and change or erase users |
| `JOOBQUI_STREAM_PING_SECONDS` | `25` | How often (1 to 3600) the live stream checks that a connection's session is still valid |
| `JOOBQUI_SECRETS_KEY` | `SESSION_SECRET` (a warning is logged) | Seals notification-channel URLs and keys and two-factor secrets; production needs it to turn 2FA on. Changing it makes them unreadable |
| `JOOBQUI_PAYLOAD_KEYS` | none | `id:key` entries (64 hex or base64 of 32 bytes; first seals, all open) for `encrypted_property` job fields |
| `JOOBQUI_PAYLOAD_KEY` | none | Same format; read when `JOOBQUI_PAYLOAD_KEYS` is unset |
| `JOOBQUI_MFA_REQUIRED_ROLES` | none | Roles that must have two-factor authentication, e.g. `admin,operator`; a word that is not a role stops the start |
| `JOOBQUI_MFA_SSO_EXEMPT` | `false` | `true`: single sign-on sessions need no local second factor |
| `JOOBQUI_OIDC_ISSUER` | none (single sign-on off) | The provider's issuer URL (https) |
| `JOOBQUI_OIDC_CLIENT_ID`, `JOOBQUI_OIDC_CLIENT_SECRET` | none | Required when the issuer is set |
| `JOOBQUI_OIDC_NAME`, `JOOBQUI_OIDC_SCOPES`, `JOOBQUI_OIDC_GROUPS_CLAIM` | `Single sign-on`, `openid email profile`, `groups` | Button label (40 characters), scopes (must include `openid`), the groups claim |
| `JOOBQUI_OIDC_ROLE_MAP` | none | `group=role,…,*=role`; empty refuses every sign-in |
| `JOOBQUI_OIDC_ALLOWED_DOMAINS` | none (any) | Email domains that may sign in |
| `JOOBQUI_OIDC_AUTO_CREATE`, `JOOBQUI_OIDC_LINK_BY_EMAIL`, `JOOBQUI_OIDC_ONLY`, `JOOBQUI_OIDC_ALLOW_PRIVATE_HOSTS` | `true`, `false`, `false`, `false` | Make accounts on first sign-in; link by verified email (risky); passwords for admins only; plain http / internal provider (development) |
| `JOOBQUI_ALERT_NOTIFICATIONS` | on | `off` (also `false`, `0`, `no`, `disabled`) stops this instance from sending alert notifications |
| `JOOBQUI_ALLOW_PRIVATE_WEBHOOKS` | `false` | `true`: webhook channels may use http and internal addresses (development) |
| `JOOBQUI_SIEM_URL`, `JOOBQUI_SIEM_TOKEN` | none | Enterprise only: the https address the audit log is streamed to (NDJSON, at least once, from the newest event at the first start) and the bearer token sent to it (write-only). One instance sends. See `OPERATIONS.md` |
| `JOOBQUI_SIEM_MAX_BACKLOG` | `100000` | Unsent events kept for the SIEM (1000 to 10,000,000); above it the oldest are dropped and counted in Redis under `joobqui:siem:dropped`. Applies at restart |
| `JOOBQUI_AUDIT_RETENTION_DAYS` | `365` | Days to keep audit events (a whole number from 1) |
| `JOOBQUI_DLQ_RETENTION_DAYS` | kept for ever | Days to keep dead letters (1 to 36500; `0` or unset keeps them) |
| `JOOBQUI_WORKFLOW_RETENTION_DAYS` | kept for ever | Days to keep finished workflows (1 to 36500; `0` or unset keeps them). Deleting cannot be undone |
| `JOOBQUI_WORKFLOW_ARCHIVE_DIR` | none (no archive) | Directory (a persistent volume) retention writes each finished run to before deleting it; a run that cannot be archived stays in Redis. The start stops if it is not writable |
| `JOOBQUI_WORKFLOW_ARCHIVE_MAX_RUNS`, `JOOBQUI_WORKFLOW_ARCHIVE_MAX_BYTES` | `50000`, `16777216` | Archived runs kept (oldest dropped beyond it; 1 to 200,000) and the largest run archived, in bytes of JSON (65,536 to 67,108,864; a bigger run stays in Redis) |
| `JOOBQUI_WORKFLOW_ARCHIVE_REDACT` | `true` | Mask secret-looking keys and error texts in archived events and keep no payloads in the stored state. A redacted archive cannot be replayed. `false` archives payloads as they were (the API still masks what it returns) |
| `JOOBQUI_RETENTION_BATCH`, `JOOBQUI_RETENTION_INTERVAL_MINUTES` | `500`, `60` | Dead letters or workflows removed per step (1 to 5000), minutes between passes (1 to 1440) |
| `JOOBQUI_POLL_PEEK` | `on` | `off` stops SDK long polls checking, before they claim tasks after waiting, that the worker's connection is still open (the check keeps a worker that died while it waited from being handed tasks; best effort, through proxies too) |
| `JOOBQUI_WORKFLOW_SCHEDULER` | `false` | `true`: the web process fires workflow schedules too (the engine's scheduler; one process leads at a time) |
| `JOOBQUI_WORKFLOW_ATTRIBUTES` | none | Search attribute names to register at start, `name:type,name:type` (keyword, int, float, bool, time) |
| `LOG_LEVEL` | `INFO` (control plane: `warn`) | Read through Crystal's `Log.setup_from_env`, which JoobQ calls. The control plane (`joobqui-control-plane serve`) reads it too and defaults to `warn` |
| `JOOBQUI_REQUEST_LOG`, `JOOBQUI_SLOW_REQUEST_MS` | `warn`, `2000` | Control plane only: the lowest request-log level printed. `error` lines are 5xx answers; `warn` lines are 4xx other than 404, and requests slower than the slow threshold; `info` is everything; `off` prints none |
| `SMTP_HOST`, `SMTP_PORT`, `SMTP_USERNAME`, `SMTP_PASSWORD`, `SMTP_FROM`, `SMTP_FROM_NAME` | `smtp.example.com`, `587`, empty, empty, the SMTP user when it is an address, else `noreply@<SMTP host>`, `JoobQ` | Mail. It is configured only when the host is not `smtp.example.com` and the user name is not empty; STARTTLS only |
| `JOOBQUI_MAIL_POSTAL_ADDRESS` | none | Control plane only: the postal address named in the footer of every Portal mail (account mails, licence and trial notices; commercial mail must carry one). One line, control characters turned into spaces, at most 200 characters (`RecoveryMail.postal_address`); empty: no address line. Set it to the address the website prints (`postalAddress` in `website/src/legal/legal-config.mjs`) |
| `CRYSTAL_WORKERS` | | Read by the Crystal runtime (worker thread count); CI runs the specs with 1 |
| `JOOBQ_PRO_LICENSE`, `JOOBQ_PRO_LICENSE_FILE` | | A JoobQ Pro key set by hand. From 0.9.0 JoobQ Pro has no licence check, so JoobQ does not read it and a connected server does not need it. The server reads it for two things only: the legacy trial mode (a server that never connected to the portal starts on its organization's trial key), and as a key to pass on to `--worker` processes built before 0.9.0, which still need one. Such a worker normally gets the key the portal delivers with the licence check-in (the web process stores it in Redis and puts it in the worker-join bundle). The server keeps a Pro key only if it was issued to the licence's organization, and a paid key only to the licence's deployment; any other key, and every developer key, is ignored with a log line |
| `JOOBQ_PRO_LICENSE_SIGNING_KEY`, `JOOBQ_PRO_LICENSE_SIGNING_KEY_FILE` | none | Control plane only: the Ed25519 PKCS#8 private key (PEM) the portal signs Pro entitlement tokens with. Absent ⇒ no Pro token is issued; an invalid key is refused and no token is minted. `generate: openssl genpkey -algorithm ed25519`. Never commit it. Only servers and `--worker` processes built before 0.9.0 use the Pro key (without one they run Core only); on 0.9.0 and later it has no effect |
| `JOOBQ_PRO_LICENSE_SIGNING_KID` | `joobq-pro-prod-1` | Control plane only: the `kid` naming the public half of the Pro signing key (must match an embedded `ProTrustedKeys` public key, and the one in the joobq_pro 0.8 shard of builds before 0.9.0) |
| `JOOBQ_PRO_PUBLIC_KEYS` | none (baked) | Development, test and CI builds only: JSON `{kid => base64url}` replacing the embedded Ed25519 Pro verification keys this server checks a Pro key against before it stores it or passes it on (JoobQ Pro itself checks no key); ignored by a release build. `script/dev-console` sets it to its own local key, so the local server accepts the keys its local portal signs |
| `JOOBQUI_PRO_KEY_TTL_DAYS` | `8` | Control plane only: the platform-wide default Pro key lifetime in days (1–3650; the default is the licence's 7-day grace plus one). A customer organization overrides it with its own `pro_key_ttl_days` (platform admin: `platform:pro-key-ttl ORG DAYS` or the platform console). A paid key's `exp` = issue time + the TTL, capped at `paid_until` + grace |
| `JOOBQUI_INSTANCE_LIMIT_ENFORCE` | `true` | Control plane only: instances of one licence above its soft limit (distinct instances checked in within an hour: pro 2, enterprise unlimited; `platform:instance-limit ORG N` overrides it) are flagged on the licensing pages and mailed to the org and platform admins (at most daily). By default the Pro key is also withheld from such an instance, from the second check-in in a row that sees it (its licence still renews; only a server built before 0.9.0 uses the key); `false` leaves only the flag and the mail. Replicas and blue/green deploys count |
| `JOOBQ_PRO_BUILD_ID` | | The build id of a JoobQ Pro workflow worker (read by the worker): runs are pinned to a build set when they start; see "Worker build ids" in `OPERATIONS.md` |
| `JOOBQ_CONFIG_FILE` | | Read by JoobQ: names another YAML file |
| `JOOBQ_ENV` | | Set to `test` to let the specs run (and flush Redis) |

`FLY_APP_NAME` is only looked at to warn when `CRYSTAL_ENV` is unset. `JOOBQUI_SESSION_IDLE` is read only to say it is not supported. Nothing reads `STRIPE_*`, `BETA_*` or the pricing variables any more. If you set Stripe secrets on Fly, `fly secrets unset` removes them.

### Performance Tuning

For high-traffic deployments:

- Increase Redis pool size (`REDIS_POOL_SIZE`)
- Deploy multiple instances behind a load balancer (the rate limits, revocations and schedule state are shared through Redis)
- Give Redis a `noeviction` or `volatile-*` memory policy, so a session revocation is not evicted and forgotten

---

## 📊 Monitoring

JoobQUI itself can be monitored through:

- `GET /metrics` for Prometheus (see above)
- Health check endpoints, all public: `GET /joobq/health/check` (served by the JoobQ library), `GET /healthz` (the process answers) and `GET /readyz` (Redis, PostgreSQL and migrations are ready)
- The `X-Request-Id` header, echoed on every `/api/v1` response and included in its error bodies
- The audit log (Audit page, `GET /api/v1/audit`)
- Application logs on standard output
- Redis monitoring tools
- PostgreSQL query performance

---

## 🤝 Support

- **Issues**: [GitHub Issues](https://github.com/azutoolkit/joobqui/issues)
- **Discussions**: [GitHub Discussions](https://github.com/azutoolkit/joobqui/discussions)
- **Documentation**: [Full Documentation](https://www.joobq.io/docs/)
- **JoobQ Documentation**: [JoobQ Docs](https://github.com/azutoolkit/joobq)

---

## 📄 License

JoobQUI is proprietary software, licensed under the [JoobQ License Agreement](https://www.joobq.io/license); see [LICENSE](LICENSE). The SDKs in `sdks/` are MIT licensed.

---

## 👥 Contributors

- **[Elias J. Perez](https://github.com/eliasjpr)** - Creator and Maintainer

---

## 🙏 Acknowledgments

- [JoobQ](https://github.com/azutoolkit/joobq) - The powerful job queue system that powers this UI
- [Azu Framework](https://azutoolkit.com/) - Modern web framework for Crystal
- [Crystal Language](https://crystal-lang.org/) - Fast, type-safe compiled language
- The Crystal community for their continuous support

---

## 🗺️ Roadmap

- [x] Email/Slack notifications for critical events (alert channels)
- [x] API rate limiting and authentication (throttles, roles, tokens, MFA, SSO)
- [x] Batch operations (bulk dead-letter, job and workflow actions)
- [ ] Advanced filtering and search capabilities
- [ ] Job comparison and diff views
- [ ] Custom dashboard widgets
- [ ] Job execution timeline visualization
- [ ] Multi-tenancy support
- [ ] Job dependency graphs
- [ ] A way to change your own password while signed in (only "Forgot password" exists)

---

**Made with ❤️ using Crystal**
