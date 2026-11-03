---
description: >-
  Complete reference matrix of all 15 console pages (/ui/*), required RBAC
  roles (viewer, operator, admin), public routes, and session-only protections.
icon: table-cells
layout:
  title:
    visible: true
  description:
    visible: true
  tableOfContents:
    visible: true
  outline:
    visible: true
  pagination:
    visible: true
---

# Console Pages & Role Permissions Matrix

This reference documents every page in the JoobQUI console (`/ui/*`), the minimum role required (`viewer`, `operator`, or `admin`), and how capabilities compare across connection modes.

---

## 1. Role Hierarchy

JoobQUI enforces a linear role hierarchy on every route:

```mermaid
flowchart LR
    Viewer["👁️ viewer<br/>(Read-only + Exports + Own 2FA)"] --> Operator["🛠️ operator<br/>(All viewer + Queue/Job/DLQ/Workflow/Schedule/Alert actions)"]
    Operator --> Admin["🔐 admin<br/>(All operator + Users/Tokens/Builds/Channels/Audit)"]
```

- Default required role by HTTP verb:
  - **`GET`**: `viewer` (except `/users`, `/tokens`, `/audit`, and `/alerts/channels`, which require `admin`).
  - **`POST` / `PUT` / `DELETE`**: `operator` (unless explicitly elevated to `admin` or lowered to `viewer` for the caller's own session/2FA).

---

## 2. Console Pages Matrix (All 15 Destinations)

| Sidebar Destination | Path (under `/ui`) | Minimum Role to View | Minimum Role to Mutate | SaaS + Private Agent (`joobqui-agent`) / Self-Hosted | SaaS Direct-Redis Mode |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **Overview** | `/` | `viewer` | — | Live WebSocket stream, throughput, queue depth, p50/p95/p99 latency (1m–7d) | Fleet & environment telemetry |
| **Workflows** | `/workflows` | `viewer` | `operator` | List/search, DAG graph, time-travel history, start, signal, query, update, cancel, terminate, cancel scope, retry step, redrive, bulk actions (up to 200) | Read-only run metadata + first 25 history events |
| **Worker builds** | `/workflow-builds` | `viewer` | `admin` | List compatibility sets, live workers & backlog; promote default, re-pin runs, retire build | Read-only compatibility sets, pinned runs, live workers & backlog |
| **Workflow archive** | `/workflow-archive` | `viewer` | `operator` | Browse archived runs on disk (`JOOBQUI_WORKFLOW_ARCHIVE_DIR`) and replay non-redacted runs | Read-only published archive metadata (`joobqui:archive:v1`) |
| **Queues** | `/queues` | `viewer` | `operator` | Depth, throughput, pause, resume, clear, change concurrency, CSV/JSON export | Waiting/processing/processed counts; pause & resume |
| **Jobs** | `/jobs`, `/jobs/:jid` | `viewer` | `operator` | Browse waiting/delayed/retrying/running jobs, masked payloads, retry ("run now"), delete | Inspect redacted JSON; enqueue published job types with JSON Schema validation |
| **Dead letters** | `/dlq` | `viewer` | `operator` | Browse, single & bulk redrive/purge, CSV/JSON export (up to 10,000 rows) | Inspect failed jobs; single compare-and-set redrive with `Idempotency-Key` |
| **Workers** | `/workers` | `viewer` | — | Registered worker processes and liveness status | Registered worker metadata (read-only) |
| **Alerts** | `/alerts` | `viewer` | `operator` (rules/ack)<br/>`admin` (channels) | Firing alerts, threshold rules, acknowledge; Email, Slack, PagerDuty & Webhook channels | In-console threshold rules (up to 32/env), 1-minute evaluation, observations |
| **Schedules** | `/schedules` | `viewer` | `operator` | YAML cron & interval schedules, next 5 runs, pause, resume, "run now" | Published definitions, last-run metadata; pause/resume when `schedule_controls: true` |
| **Workflow schedules** | `/workflow-schedules` | `viewer` | `operator` (pause/trigger)<br/>`admin` (CRUD/backfill) | Create, update, delete, pause, resume, trigger now, backfill | Read-only native definitions, pause status & last/next-run metadata |
| **Access** | `/access` | `admin` | `admin` | Manage accounts, roles, activation, erasure, 2FA reset, and API tokens | Manage organization members & roles (serializable & audited) |
| **Audit** | `/audit` | `admin` (`operator` in SaaS org view) | — | Search audit trail by actor/action/outcome/target; export up to 10,000 rows (CSV/JSON) | Paginated organization operation & security audit records |
| **Security** | `/security` | `viewer` | `viewer` (own 2FA)<br/>`admin` (org tokens) | Enrol/disable own TOTP 2FA & recovery codes | Inspect shared-login policy; admins issue/revoke 30-day org/env tokens |
| **Settings** | `/settings` | `viewer` | `admin` | Instance capabilities, retention status, and configuration summary | Edit workspace/environment display names; enable/disable environments |

---

## 3. Public Routes (No Authentication Required)

| Path | Purpose |
| :--- | :--- |
| `GET /ui/login`, `/ui/signup`, `/ui/forgot`, `/ui/reset`, `/ui/verify` | Browser authentication and account recovery screens |
| `GET /api/v1/capabilities` | Reports sign-up mode (`closed`, `invite`, `open`), OIDC availability, and feature flags |
| `GET /api/v1/openapi.json` | OpenAPI 3.1 specification with `x-required-role` annotations |
| `POST /api/v1/session`, `POST /api/v1/session/mfa` | Password sign-in and TOTP / recovery-code verification |
| `POST /api/v1/accounts` | Account sign-up (when `JOOBQUI_SIGNUP` is `invite` or `open`) |
| `POST /api/v1/password/forgot`, `/password/reset`, `/email/verify`, `/email/verify/resend` | Password reset and email verification flows |
| `GET /api/v1/auth/oidc/start`, `GET /api/v1/auth/oidc/callback` | OpenID Connect PKCE login flow |
| `GET /joobq/health/check`, `GET /health/live`, `GET /health/ready` | Load-balancer and container orchestrator health probes |

---

## 4. Session-Only Operations (`403 session_required`)

{% hint style="warning" %}
To prevent a leaked API token from escalating privileges or exfiltrating credentials, the following `admin` operations **refuse stored database API tokens** (`403 session_required`) and require an interactive browser session (or an environment token when `JOOBQUI_ALLOW_ENV_TOKEN_ADMIN=true`):
{% endhint %}

- Creating or revoking API tokens (`POST /api/v1/tokens`, `DELETE /api/v1/tokens/:id`)
- Modifying user roles or active status (`PUT /api/v1/users/:id`)
- Erasing or exporting user data (`POST /api/v1/users/:id/erase`, `GET /api/v1/users/:id/export`)
- Resetting another user's 2FA (`POST /api/v1/users/:id/mfa/reset`)
- Creating, updating, deleting, or testing notification channels (`/api/v1/alerts/channels*`)
