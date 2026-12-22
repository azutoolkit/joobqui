---
description: >-
  Maintainer guide to how the JoobQUI repository builds the server and its
  console, and how to run the stack locally.
---

# 🏗️ Repository Layout & Local Stack

This page says how the repository builds JoobQUI (one binary, `joobqui-selfhosted`, and one Nuxt console) from its Crystal + Azu + CQL + Nuxt source tree, and how to run and test it on your machine.

---

## 🧩 What the Repository Builds

```mermaid
flowchart TB
    UI["🎨 Nuxt console (frontend/) · static files under /ui/"]
    Bin["💎 bin/joobqui-selfhosted (src/self_hosted.cr) · /api/v1, /metrics, --worker, command-line tasks"]
    PG["🐘 PostgreSQL (src/db/schema.cr) · accounts, tokens, audit events, notification channels, settings"]
    Redis["🟥 Redis · JoobQ queues and workflows, live stream, shared state"]

    UI --> Bin
    Bin --> PG
    Bin --> Redis
```

| Part | Where | Notes |
| :--- | :--- | :--- |
| **Server** (`bin/joobqui-selfhosted`) | `src/self_hosted.cr` (builds on `src/app.cr`) · `Dockerfile.selfhosted` | `JoobQUI.handler_stack` → `Api::Server` (`/api/v1/*`); the same binary runs `--worker`, `--demo-worker` and the command-line tasks |
| **Console** | `frontend/` | Built with `nuxt generate` (`NUXT_APP_BASE_URL=/ui/ NUXT_PUBLIC_MOCK_MODE=false`) and served by the server from `JOOBQUI_UI_DIR` |
| **Database schema** | `src/db/schema.cr`, migrations in `db/migrations/` | Applied at start by `JoobQUI.migrate!` |

---

## 🚀 Start the Local Stack (`script/dev`)

`script/dev` (`script/dev-console`) starts the server on `https://localhost:4444/ui/`, a Redis of its own, a queue worker (`--worker`) and a demo workflow worker (`--demo-worker`). It sets the connections in the environment, so the setup page does not open. `script/polyglot-demo` then adds SDK workers in nine languages and continuous job and workflow traffic (`examples/polyglot-demo/README.md`).

### Prerequisites
- Crystal `1.22.2`, installed shards (`shards install`)
- PostgreSQL on `localhost:5432` with permission to create databases (`psql`, `createdb`)
- Redis tools (`redis-server`, `redis-cli`), OpenSSL, Python 3
- Node and frontend dependencies (`cd frontend && pnpm install --frozen-lockfile`)

```sh
script/dev
```

- **Console**: `https://localhost:4444/ui/` (queues, jobs, workflows, schedules, accounts, settings)
- **Admin email**: `developer@example.test`
- **Password**: printed on startup and saved in `secrets/local-development/password`
- **TLS certificate**: trust `secrets/local-development/ca.pem` in your browser, or accept the certificate warning on `https://localhost:4444`.

Useful flags:
- `script/dev --build` rebuilds the server and the console after source changes.
- `script/dev --setup-only` prepares the builds and the database without starting anything.
- `Ctrl-C` stops every process of the stack.

---

## 🗄️ Local Services and Data

| Service | Address | Purpose |
| :--- | :--- | :--- |
| **Server and console** | `https://localhost:4444` | The `/api/v1/*` API and the operator console |
| **Redis** | `127.0.0.1:6392` | Queues, workflows and shared state (data in `tmp/console-dev/redis`) |
| **PostgreSQL** | `localhost:5432` | The database `joobqui_local_selfhost` |

Builds, logs and the data directory are in `tmp/console-dev/`. The certificate authority, the password and the generated secrets are in `secrets/local-development/`. Both directories are ignored by git.

---

## 🧪 Run Command-Line Tasks Against the Local Stack

While `script/dev` is running, run the tasks with the binary it built, in its environment:

```sh
export DATABASE_URL="postgres://localhost:5432/joobqui_local_selfhost"
export SESSION_SECRET="$(cat secrets/local-development/session_secret)"
export JOOBQUI_SECRETS_KEY="$(cat secrets/local-development/secrets_key)"
export REDIS_HOST="127.0.0.1"
export REDIS_PORT="6392"
export JOOBQUI_DATA_DIR="tmp/console-dev/selfhosted-data"

# Check PostgreSQL, Redis and the session secret
./tmp/console-dev/selfhosted doctor

# Create an operator account
JOOBQUI_ACCOUNT_PASSWORD="OperatorPass123!" \
  ./tmp/console-dev/selfhosted accounts:create operator@example.test operator1 --role operator
```

---

## 🩹 Troubleshooting

- **Port 4444 or 6392 is in use.** A previous stack is still running. Stop it, then start again:

  ```sh
  pkill -f "tmp/console-dev" || true
  ```

- **A change does not show in the console.** Run `script/dev --build`: it rebuilds the server and the console before it starts.
- **The browser refuses `https://localhost:4444`.** Trust the local certificate authority. On macOS:

  ```sh
  sudo security add-trusted-cert -d -r trustRoot -k /Library/Keychains/System.keychain secrets/local-development/ca.pem
  ```
