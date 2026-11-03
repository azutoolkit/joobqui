# Local development

Run one SaaS console with a private operational API and sample queue/workflow workers.

## Start

Prerequisites: Crystal 1.22.2, installed shards (`shards install`), PostgreSQL
on localhost:5432 with permission to create databases, Redis tools, OpenSSL,
Python 3, Node and frontend dependencies (`cd frontend && pnpm install --frozen-lockfile`).

```sh
script/dev
```

- Console: **https://localhost:4443/ui/**
- Account: `developer@example.test`
- Password: read `secrets/local-development/password`.
- Trust `secrets/local-development/ca.pem` in your browser, or accept its local
  certificate warning. Backend TLS uses that CA with certificate verification.

Sign in once. The local environment is selected automatically. There is no
second console on port 4444 and no activation or payment step. `script/dev-console`
is the launcher (`script/dev` delegates to it).

`script/dev --build` rebuilds binaries and the frontend after source changes.
`script/dev --setup-only` prepares builds and databases without starting services.
Ctrl-C stops all stack processes. Keep generated secrets and data for repeat runs.

## Local services and data

| Service | Address | Purpose |
|---|---|---|
| SaaS | https://localhost:4443 | UI, identity, organizations, environment authorization, audit |
| Private operations service | https://localhost:4445 | Full `src/services/api/` functionality; signed requests only, no UI |
| Redis | 127.0.0.1:6392 | Sample queues and workflows |
| PostgreSQL | localhost:5432 | `joobqui_local_issuer` and `joobqui_local_selfhost` databases |

Database names are retained for compatibility with the earlier local setup.
The launcher uses its own environment and credentials, not `.env`, production
variables or your Redis on 6379. Redis data lives in `tmp/console-dev/redis`.
Builds and logs are in `tmp/console-dev`; credentials and certificates are in
`secrets/local-development`. Both directories are ignored by Git.

The operations service and queue worker share `tmp/console-dev/joobq.yml`.
Edit that file to change the local queues/schedules and restart. By default,
`TestJob` runs every 10 seconds and `FailJob` every 30 seconds, providing queue,
metrics and dead-letter traffic. The workflow worker registers `smoke-test`,
`order-fulfilment` and `ledger-close`.

## Try the console

- **Environment activity:** queue throughput, latency and live updates.
- **Queues / Jobs / Dead letters:** pause/resume, concurrency, retry/delete,
  re-drive/purge and CSV/JSON exports.
- **Workflows:** start `smoke-test`, open its graph/history, then try
  `order-fulfilment` and send `approve` when it waits for manager approval.
  `ledger-close` demonstrates a timeout. Bulk controls, queries, updates,
  replay, migration, scopes and build operations use the existing API.
- **Schedules:** run, pause or resume the configured JoobQ schedules.
- **Workflow schedules / Worker builds / Archive:** existing worker/engine
  capabilities apply. `script/dev` configures `JOOBQUI_WORKFLOW_ARCHIVE_DIR`
  (`tmp/console-dev/workflow-archive`), `JOOBQUI_WORKFLOW_RETENTION_DAYS=7`
  and `JOOBQUI_WORKFLOW_ARCHIVE_REDACT=false` on the local operations service
  and seeds a sample archived `smoke-test` run. See
  [service configuration](operations-services.md).
- **Alerts:** rules, acknowledgements and notification channels. Delivery still
  requires the respective provider credentials in the private service.
- **Access / Security / Audit / Settings:** SaaS organization roles, credentials,
  central audit and environment management.

## Checks

With the local stack running and Chrome installed:

```sh
node script/fixtures/check_console.mjs
```

This signs in through the UI, exercises sample queue/workflow operations and
exports, verifies scoped routes and private-service protection, visits the
operational pages and checks the live stream. It changes only the local fixture
queue and starts a sample workflow.

```sh
CRYSTAL_CACHE_DIR=tmp/crystal-cache crystal spec spec/operations
cd frontend
pnpm typecheck
pnpm test
```

The gateway/grant specs above require no live Redis or PostgreSQL. The full
`crystal spec` suite flushes its Redis: use a disposable test instance, never
the local development Redis. The existing `script/e2e` tests the legacy
operational contract separately; the single-console smoke test is above.

For a UI-only demo, `cd frontend && pnpm dev`, then open `/?demo=1`. Operational
actions in that mode use synthetic data. Rebuild the generated console for the
complete HTTPS local stack.
