---
description: >-
  Creator and maintainer guide to how the JoobQUI monorepo builds its two
  product binaries, dual Nuxt consoles, and CQL schemas — plus running the full
  Control Plane + Self-Hosted stack locally.
icon: laptop-code
---

# 🏗️ Product Monorepo & Local Multi-Stack Architecture

As the creator and maintainer of **JoobQUI**, this guide explains how the single repository builds **two distinct binaries** (`joobqui-control-plane` and `joobqui-selfhosted`) from one shared Crystal + Azu + CQL + Nuxt source tree, and how to run and test both services together locally.

---

## 🧩 How the JoobQUI Monorepo Builds Two Products

```mermaid
flowchart TB
    subgraph Frontend["🎨 Nuxt 4 Frontend (frontend/)"]
        CP_UI["NUXT_CONTROL_PLANE=true · srcDir: frontend/console/ · License & Deployment Portal"]
        SH_UI["NUXT_CONTROL_PLANE=false · srcDir: frontend/ · Self-Hosted Operator Console"]
        SharedUI["Shared Components, Stores, Drivers & /documentation Portal"]
        SharedUI --> CP_UI
        SharedUI --> SH_UI
    end

    subgraph Crystal["💎 Crystal + Azu Backend (src/)"]
        CP_Bin["bin/joobqui-control-plane (src/control.cr) · License Portal + Smart Tokens + Creator Admin"]
        SH_Bin["bin/joobqui-selfhosted (src/self_hosted.cr) · LicensedGate + Api::Server + Workers + SelfHosted::Cli"]
    end

    subgraph Schemas["🐘 PostgreSQL CQL Schemas (src/db/)"]
        CP_DB["CONTROL_PLANE_DB & IDENTITY_DB · Organizations, Subscriptions, Licensed Deployments"]
        SH_DB["JOOBQ_DB (src/db/schema.cr) · Local Accounts, Tokens, Audit Events, Notification Channels"]
    end

    CP_UI --> CP_Bin
    SH_UI --> SH_Bin
    CP_Bin --> CP_DB
    SH_Bin --> SH_DB
```

| Product Binary | Entry Point & Dockerfile | Frontend Build Mode | Middleware Gate & Router | Database Schema |
| :--- | :--- | :--- | :--- | :--- |
| **1. Control Plane License Portal** (`bin/joobqui-control-plane`) | `src/control.cr` · `Dockerfile` | `NUXT_CONTROL_PLANE=true` (`frontend/console/`) | `ControlPlane::OperationsHandler` + `ApiBoundary` + `Azu::Router` (`/v1/licensing/*`, `/v1/platform/*`) | `src/db/control_plane_schema.cr` & `src/db/identity_schema.cr` (`ControlPlane::Migrations`) |
| **2. Licensed Self-Hosted** (`bin/joobqui-selfhosted`) | `src/self_hosted.cr` (builds on `src/app.cr`) · `Dockerfile.selfhosted` | `NUXT_CONTROL_PLANE=false` (`frontend/`) | `Licensing::LicensedGate` → `JoobQUI.handler_stack` → `Api::Server` (`/api/v1/*`) | `src/db/schema.cr` (`JoobQUI.migrate!`) |

---

## 🚀 Start the Full Local Stack (`script/dev`)

`script/dev` (`script/dev-console`) starts **both** the Control Plane License Portal and a Licensed Self-Hosted JoobQUI instance (connected with a real `jq_lic_<jwt>.<secret>` Smart License Token), along with Redis, queue workers (`--worker`), and workflow workers (`--demo-worker`).

### Prerequisites
- Crystal `1.22.2`, installed shards (`shards install`)
- PostgreSQL on `localhost:5432` with permission to create databases
- Redis tools (`redis-server`, `redis-cli`), OpenSSL, Python 3
- Node and frontend dependencies (`cd frontend && pnpm install --frozen-lockfile`)

```sh
script/dev
```

- **Control Plane Portal**: `https://localhost:4443/ui/` (Creator Admin at `/ui/platform`, Customer License Portal at `/ui/licensing`)
- **Self-Hosted Console**: `https://localhost:4444/ui/` (Queues, Jobs, Workflows, Schedules, Local Users/SSO, Settings)
- **Admin Email (both apps)**: `developer@example.test`
- **Password (both apps)**: printed on startup and saved in `secrets/local-development/password`
- **TLS Certificate**: Trust `secrets/local-development/ca.pem` in your browser, or accept the local certificate warning on `https://localhost:4443` and `https://localhost:4444`.

Useful flags:
- `script/dev --build` rebuilds the Crystal binaries and both Nuxt UI bundles after source changes.
- `script/dev --setup-only` prepares builds, databases, and the local `jq_lic_...` token without starting services.
- `Ctrl-C` stops all stack processes cleanly.

---

## 🗄️ Local Services and Data

| Service | Address | Purpose |
| :--- | :--- | :--- |
| **Control Plane License Portal** | `https://localhost:4443` | License tiers, `jq_lic_` token minting, deployment registration, `/v1/licensing/heartbeat`, `/ui/platform` |
| **Licensed Self-Hosted Console** | `https://localhost:4444` | Full `/api/v1/*` operator console, local accounts/seats, queue & workflow management |
| **Redis** | `127.0.0.1:6392` | Self-hosted queues, workflows, and cached license token (`joobqui:license:active_token:<id>`) |
| **PostgreSQL** | `localhost:5432` | `joobqui_local_issuer` (Control Plane) and `joobqui_local_selfhost` (Self-Hosted) |

---

## 🧪 Testing Self-Hosted CLI Commands Against Your Local Instance

While `script/dev` is running, you can test the Self-Hosted CLI (`bin/joobqui-selfhosted`) against the local self-hosted database and license:

```sh
# Read the local environment variables from secrets/local-development/environment.json
export DATABASE_URL="postgres://localhost:5432/joobqui_local_selfhost"
export SESSION_SECRET="$(cat secrets/local-development/session_secret)"
export REDIS_HOST="127.0.0.1"
export REDIS_PORT="6392"
export SSL_CERT_FILE="secrets/local-development/ca.pem"
export JOOBQUI_LICENSE="$(jq -r .license_token secrets/local-development/environment.json)"
export JOOBQUI_LICENSE_ISSUER="https://localhost:4443"
# Read only by a non-release build (a --release binary trusts only its compiled-in keys).
export JOOBQUI_LICENSE_PUBLIC_KEYS_FILE="secrets/local-development/authly_public_keys.json"
export JOOBQUI_PUBLIC_ORIGIN="https://localhost:4444"

# Inspect license tier, seat usage, and expiry
./bin/joobqui-selfhosted license:status

# Trigger an online heartbeat and cache any rotated token into Redis
./bin/joobqui-selfhosted license:refresh

# Run connectivity and license diagnostics
./bin/joobqui-selfhosted doctor
```
