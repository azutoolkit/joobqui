---
description: >-
  Creator and maintainer guide to how the JoobQUI monorepo builds its three
  product targets, dual Nuxt consoles, and CQL schemas — plus running the full
  multi-service stack locally.
icon: laptop-code
---

# 🏗️ Product Monorepo & Local Multi-Stack Architecture

As the creator and maintainer of **JoobQUI**, this guide explains how the single repository is architected to produce **three distinct deployment products** from one shared Crystal + Azu + CQL + Nuxt source tree, and how to run and verify the complete multi-service stack locally.

---

## 🧩 How the JoobQUI Monorepo Builds Three Products

```mermaid
flowchart TB
    subgraph Frontend["🎨 Nuxt 4 Frontend (frontend/)"]
        CP_UI["NUXT_CONTROL_PLANE=true · srcDir: frontend/console/ · Multi-Tenant SaaS Shell"]
        SH_UI["NUXT_CONTROL_PLANE=false · srcDir: frontend/ · Single-Tenant Self-Hosted Shell"]
        SharedUI["Shared Components, Stores, Drivers & /documentation Portal"]
        SharedUI --> CP_UI
        SharedUI --> SH_UI
    end

    subgraph Crystal["💎 Crystal + Azu Backend (src/)"]
        CP_Bin["bin/joobqui (src/control.cr) · SaaS Control Plane + Authly OAuth/PKCE + Stripe Licensing"]
        SH_Bin["bin/joobqui-selfhosted (src/self_hosted.cr) · LicensedGate + Api::Server + SelfHosted::Cli"]
        Ag_Bin["bin/joobqui-agent (src/operations_agent.cr) · Operations::Gate + Api::Server (Headless)"]
        Wk_Bin["bin/joobqui-worker (src/queue_worker.cr) · JoobQ Worker + Leader Schedule Runner"]
    end

    subgraph Schemas["🐘 PostgreSQL CQL Schemas (src/db/)"]
        CP_DB["CONTROL_PLANE_DB & IDENTITY_DB · Organizations, Environments, Licenses, Authly Ledgers"]
        SH_DB["JOOBQ_DB (src/db/schema.cr) · Accounts, Tokens, Audit Events, Notification Channels"]
    end

    CP_UI --> CP_Bin
    SH_UI --> SH_Bin
    CP_Bin --> CP_DB
    SH_Bin --> SH_DB
```

| Product Binary | Entry Point & Dockerfile | Frontend Build Mode | Middleware Gate & Router | Database Schema |
| :--- | :--- | :--- | :--- | :--- |
| **1. SaaS Control Plane** (`bin/joobqui`) | `src/control.cr` · `Dockerfile` | `NUXT_CONTROL_PLANE=true` (`frontend/console/`) | `ControlPlane::OperationsHandler` + `ApiBoundary` + `Azu::Router` (`/v1/*`) | `src/db/control_plane_schema.cr` & `src/db/identity_schema.cr` (`ControlPlane::Migrations`) |
| **2. Licensed Self-Hosted** (`bin/joobqui-selfhosted`) | `src/self_hosted.cr` (builds on `src/app.cr`) · `Dockerfile.selfhosted` | `NUXT_CONTROL_PLANE=false` (`frontend/`) | `Licensing::LicensedGate` → `JoobQUI.handler_stack` → `Api::Server` (`/api/v1/*`) | `src/db/schema.cr` (`JoobQUI.migrate!`) |
| **3. Private Operations Agent** (`bin/joobqui-agent` + `bin/joobqui-worker`) | `src/operations_agent.cr` & `src/queue_worker.cr` · `Dockerfile.agent` | Headless (no static UI served) | `Operations::Gate` (verifies 30s signed grants) → `Api::Server` (`/api/v1/*`) | `src/db/schema.cr` (optional; runs against Redis + optional Postgres) |

{% hint style="info" %}
**Shared Operational Core (`Api::Server`)**: Both `joobqui-selfhosted` and `joobqui-agent` mount the exact same `JoobQUI::Api::Server` (`src/services/api/server.cr`) and `/api/v1/*` `Azu::Endpoint` structs (`src/endpoints/api/`). When a customer uses the SaaS Control Plane with a Private Operations Agent, `ControlPlane::OperationsGateway` proxies `/v1/environments/:id/console/api/v1/*` requests to the customer's `joobqui-agent` with a 30-second single-use HMAC grant!
{% endhint %}

---

## 🚀 Start the Full Local Stack (`script/dev`)

Run one SaaS console with a private operational API (`joobqui-agent`) and sample queue/workflow workers.

### Prerequisites
- Crystal `1.22.2`, installed shards (`shards install`)
- PostgreSQL on `localhost:5432` with permission to create databases
- Redis tools (`redis-server`, `redis-cli`), OpenSSL, Python 3
- Node and frontend dependencies (`cd frontend && pnpm install --frozen-lockfile`)

```sh
script/dev
```

- **Console**: `https://localhost:4443/ui/`
- **Account**: `developer@example.test`
- **Password**: read `secrets/local-development/password`
- **TLS Certificate**: Trust `secrets/local-development/ca.pem` in your browser, or accept its local certificate warning. Backend TLS uses that CA with certificate verification.

Sign in once. The local environment is selected automatically. There is no second console on port `4444` and no activation or payment step. `script/dev-console` is the launcher (`script/dev` delegates to it).

- `script/dev --build` rebuilds binaries and the frontend after source changes.
- `script/dev --setup-only` prepares builds and databases without starting services.
- `Ctrl-C` stops all stack processes. Keep generated secrets and data for repeat runs.

---

## 🗄️ Local Services and Data

| Service | Address | Purpose |
| :--- | :--- | :--- |
| **SaaS Control Plane** | `https://localhost:4443` | UI, identity, organizations, environment authorization, central audit |
| **Private Operations Service** | `https://localhost:4445` | Full `src/services/api/` functionality; signed requests only, no UI |
| **Redis** | `127.0.0.1:6392` | Sample queues and workflows |
| **PostgreSQL** | `localhost:5432` | `joobqui_local_issuer` and `joobqui_local_selfhost` databases |

Database names are retained for compatibility with the earlier local setup. The launcher uses its own environment and credentials, not `.env`, production variables, or your Redis on `6379`. Redis data lives in `tmp/console-dev/redis`. Builds and logs are in `tmp/console-dev`; credentials and certificates are in `secrets/local-development`. Both directories are ignored by Git.

The operations service and queue worker share `tmp/console-dev/joobq.yml`. Edit that file to change the local queues/schedules and restart. By default, `TestJob` runs every 10 seconds and `FailJob` every 30 seconds, providing queue, metrics, and dead-letter traffic. The workflow worker registers `smoke-test`, `order-fulfilment`, and `ledger-close`.

---

## 🧪 Try the Console End-to-End

- **Environment activity**: Queue throughput, latency, and live updates.
- **Queues / Jobs / Dead letters**: Pause/resume, concurrency, retry/delete, redrive/purge, and CSV/JSON exports.
- **Workflows**: Start `smoke-test`, open its graph/history, then try `order-fulfilment` and send `approve` when it waits for manager approval. `ledger-close` demonstrates a timeout. Bulk controls, queries, updates, replay, migration, scopes, and build operations use the existing API.
- **Schedules**: Run, pause, or resume the configured JoobQ schedules.
- **Workflow schedules / Worker builds / Archive**: Existing worker/engine capabilities apply. `script/dev` configures `JOOBQUI_WORKFLOW_ARCHIVE_DIR` (`tmp/console-dev/workflow-archive`), `JOOBQUI_WORKFLOW_RETENTION_DAYS=7`, and `JOOBQUI_WORKFLOW_ARCHIVE_REDACT=false` on the local operations service and seeds a sample archived `smoke-test` run. See [Private Operations Services](operations-services.md).
- **Alerts**: Rules, acknowledgements, and notification channels. Delivery still requires the respective provider credentials in the private service.
- **Access / Security / Audit / Settings**: SaaS organization roles, credentials, central audit, and environment management.

---

## ✅ Creator Verification & Golden Contract Checks

With the local stack running and Chrome installed:

```sh
node script/fixtures/check_console.mjs
```

This signs in through the UI, exercises sample queue/workflow operations and exports, verifies scoped routes and private-service protection, visits the operational pages, and checks the live stream.

```sh
# 1. Fast gateway & grant specs (no live Redis or PostgreSQL needed)
CRYSTAL_CACHE_DIR=tmp/crystal-cache crystal spec spec/operations

# 2. Golden OpenAPI & wire contract snapshot check
# (Regenerate with UPDATE_GOLDEN=1 crystal spec spec/golden/contract_spec.cr and review diff)
JOOBQ_ENV=test REDIS_HOST=localhost REDIS_PORT=6391 \
  DATABASE_URL=postgres://postgres@localhost:5432/joobqui_test \
  SESSION_SECRET=spec-only-secret-0123456789abcdef0123456789abcdef \
  crystal spec spec/golden/contract_spec.cr

# 3. Frontend TypeScript, Vitest & Nuxt static builds
cd frontend
pnpm typecheck
pnpm test
```

{% hint style="danger" %}
**Test Redis Warning**: The full `crystal spec` suite runs `FLUSHDB` against its target Redis (`REDIS_PORT=6391`). Always point `crystal spec` at a disposable test Redis instance — never at your local development Redis (`6392`) or a shared environment!
{% endhint %}

For a UI-only demo, run `cd frontend && pnpm dev`, then open `/?demo=1`. Operational actions in that mode use synthetic data.
