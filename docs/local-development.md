---
description: >-
  Maintainer guide to how the JoobQUI repository builds its one binary and the
  Nuxt console, and how to run the stack locally.
icon: laptop-code
---

# 🏗️ Repository layout and local development

**JoobQUI** is one product built from one Crystal + Azu + CQL + Nuxt source tree: the binary `joobqui-selfhosted`, which
serves the console, its API and the SDK gateway. It is free, MIT-licensed software: a local build needs no licence, no
key and no outside service.

---

## 🧩 What the repository builds

```mermaid
flowchart TB
    UI["🎨 Nuxt 4 console (frontend/) · built with nuxt generate, served under /ui/"]
    Bin["💎 bin/joobqui-selfhosted (src/self_hosted.cr, on src/app.cr) · Api::Server + SDK gateway + workers + CLI tasks"]
    DB["🐘 PostgreSQL (src/db/schema.cr, db/migrations/) · accounts, tokens, audit events, notification channels, settings"]
    Redis[("Redis · queues, workflow histories, leases")]

    UI --> Bin
    Bin --> DB
    Bin --> Redis
```

| Part | Entry point | Notes |
| :--- | :--- | :--- |
| **Server** (`bin/joobqui-selfhosted`) | `src/self_hosted.cr` (builds on `src/app.cr`) · `Dockerfile.selfhosted` | `JoobQUI.handler_stack` → `Api::Server` (`/api/v1/*`), the SDK gateway (`/api/v1/sdk/*`), `/metrics`, the static console (`/ui/`) |
| **Console** | `frontend/` | `NUXT_PUBLIC_MOCK_MODE=true pnpm dev` needs no backend; `false` talks to `/api/v1` |
| **Database** | `src/db/schema.cr`, `db/migrations/` | Applied at start (`JoobQUI.migrate!`) |
| **SDKs** | `templates/sdks/` → `sdks/` | Rendered by `joobqui-selfhosted sdk:generate` |

---

## 🚀 Start the local stack (`script/dev`)

`script/dev` (`script/dev-console`) starts a JoobQUI server with its own Redis, a queue worker (`--worker`) and a
workflow worker (`--demo-worker`). `script/polyglot-demo` then adds workers in nine more languages and continuous job
and workflow traffic (`examples/polyglot-demo/README.md`).

### Prerequisites
- Crystal `1.22.2`, installed shards (`shards install`)
- PostgreSQL on `localhost:5432` with permission to create databases
- Redis tools (`redis-server`, `redis-cli`), OpenSSL, Python 3
- Node and frontend dependencies (`cd frontend && pnpm install --frozen-lockfile`)

```sh
script/dev
```

- **Console**: `https://localhost:4444/ui/` (Queues, Jobs, Workflows, Schedules, Users/SSO, Settings)
- **Admin email**: `developer@example.test`
- **Password**: printed on startup and saved in `secrets/local-development/password`
- **TLS certificate**: trust `secrets/local-development/ca.pem` in your browser, or accept the local certificate warning on `https://localhost:4444`.

Useful flags:
- `script/dev --build` rebuilds the Crystal binary and the console bundle after source changes.
- `script/dev --setup-only` prepares the build and the database without starting services.
- `Ctrl-C` stops all stack processes cleanly.

---

## 🗄️ Local services and data

| Service | Address | Purpose |
| :--- | :--- | :--- |
| **Console and API** | `https://localhost:4444` | The `/api/v1/*` operator console, accounts, queue and workflow management, the SDK gateway |
| **Redis** | `127.0.0.1:6392` | Queues and workflows |
| **PostgreSQL** | `localhost:5432` | `joobqui_local_selfhost` |

---

## 🧪 Running CLI tasks against the local instance

While `script/dev` is running, the CLI (`bin/joobqui-selfhosted`) works against the same database and Redis:

```sh
export DATABASE_URL="postgres://localhost:5432/joobqui_local_selfhost"
export SESSION_SECRET="$(cat secrets/local-development/session_secret)"
export REDIS_HOST="127.0.0.1"
export REDIS_PORT="6392"

# Connectivity diagnostics: PostgreSQL, Redis, the session secret
./bin/joobqui-selfhosted doctor

# Create an account
JOOBQUI_ACCOUNT_PASSWORD="OperatorPass123!" ./bin/joobqui-selfhosted accounts:create operator@example.test operator1 --role operator
```

See `LOCAL_DEVELOPMENT_GUIDE.md` at the repository root for the polyglot demo and troubleshooting.
