# JoobQUI Documentation Hub

Welcome to **JoobQUI**—your live operator console and mission control for [JoobQ](https://github.com/azutoolkit/joobq) background job queues and [joobq-pro](https://github.com/azutoolkit/joobq-pro) durable workflows.

Whether you're debugging a stubborn dead-letter job at 2:00 AM, orchestrating multi-step Saga workflows with human-in-the-loop approvals, or rolling out a new worker build without dropping a single in-flight activity, this documentation is organized to get you answers fast.

---

## 🧭 Where Should You Start?

This documentation follows the [Diátaxis framework](https://diataxis.fr/), organized into four distinct sections depending on what you need right now:

```mermaid
flowchart TD
    Start["👋 What are you trying to do?"]

    Start -->|"Learn by doing<br/>(Hands-on & guided)"| Tutorials["🎓 Tutorials<br/>Step-by-step lessons"]
    Start -->|"Solve a specific task<br/>(Practical recipes)"| HowTo["🛠️ How-To Guides<br/>Goal-oriented playbooks"]
    Start -->|"Look up exact facts<br/>(Flags, APIs, permissions)"| Reference["📖 Reference<br/>Tables, CLI & SDK specs"]
    Start -->|"Understand the big picture<br/>(Why & how it works)"| Explanation["💡 Explanation<br/>Architecture & mental models"]

    Tutorials --> T1["01. Your First 10 Minutes"]
    Tutorials --> T2["02. Your First Durable Workflow"]
    Tutorials --> T3["03. Schedules & Alerts"]

    HowTo --> H1["Connect Your Environment"]
    HowTo --> H2["Triage & Redrive Dead Letters"]
    HowTo --> H3["Operate Workflows in Production"]
    HowTo --> H4["Zero-Downtime Worker Builds"]
    HowTo --> H5["Encrypt Job Payloads at Rest"]
    HowTo --> H6["Configure RBAC, SSO & MFA"]
    HowTo --> H7["Deploy Licensed Self-Hosted"]

    Reference --> R1["Console & RBAC Matrix"]
    Reference --> R2["Environment Variables & YAML"]
    Reference --> R3["CLI & Crystal Worker SDK"]
    Reference --> R4["API, Webhooks & Metrics"]

    Explanation --> E1["Architecture & Deployment Models"]
    Explanation --> E2["Workflows, Event Sourcing & Sagas"]
    Explanation --> E3["Security, Grants & Data Governance"]
```

---

## 🎓 Tutorials — *Learn by Doing*

New to JoobQUI? Start here. Each tutorial takes you through a complete, hands-on journey in a safe local environment with immediate visual feedback in the console.

| Tutorial | What You'll Build & Operate | Time |
| :--- | :--- | :--- |
| [**1. Your First 10 Minutes with JoobQUI**](tutorials/01-first-10-minutes.md) | Spin up the local stack, watch live WebSocket telemetry, pause and resize a queue, and rescue a failed job from the Dead Letter Queue. | ~10 min |
| [**2. Build & Operate a Durable Workflow**](tutorials/02-your-first-durable-workflow.md) | Run an e-commerce order workflow in `joobq-pro`, send a live manager approval signal, scrub the Time-Travel history slider, and watch a Saga unwind when packing fails. | ~15 min |
| [**3. Automate Schedules & Catch Trouble Early**](tutorials/03-schedules-and-alerts.md) | Trigger cron and interval schedules on demand, configure a recurring workflow schedule, and set up an alert rule that catches queue backlogs before users notice. | ~10 min |

---

## 🛠️ How-To Guides — *Accomplish a Goal*

Ready to wire up production, respond to an incident, or lock down security? Pick a recipe:

- [**Connect Your Workers & Environment to the SaaS Console**](how-to/connect-your-environment.md) — Choose between the full-featured Private Operations Service (`joobqui-agent`) and Direct Redis with Crystal metadata publishers (`JobRegistryPublisher` and `OperationsPublisher`).
- [**Triage, Redrive, and Export Dead Letters**](how-to/triage-and-redrive-dead-letters.md) — Pause a struggling queue, inspect masked payloads, re-drive single or bulk dead letters safely, and export CSV/JSON incident reports.
- [**Signal, Cancel, Replay, and Bulk-Manage Workflows**](how-to/operate-workflows-in-production.md) — Search runs by custom attributes, send validated updates, cancel an isolated scope, execute bulk operations with `dry_run`, and replay archived histories.
- [**Roll Out Worker Builds Without Breaking In-Flight Runs**](how-to/zero-downtime-worker-builds.md) — Pin runs to worker build compatibility sets (`JOOBQ_PRO_BUILD_ID`), promote new code, drain open runs, and retire old builds cleanly.
- [**Encrypt Sensitive Job Fields at Rest**](how-to/seal-sensitive-job-payloads.md) — Seal PII and secrets with AES-256-GCM (`encrypted_property` + `JOOBQUI_PAYLOAD_KEYS`) and rotate encryption keys with zero downtime.
- [**Set Up Roles, API Tokens, TOTP 2FA, and OIDC Single Sign-On**](how-to/configure-rbac-sso-and-mfa.md) — Configure `viewer`, `operator`, and `admin` access, issue bearer tokens for scripts, enforce MFA, and connect Okta, Google Workspace, or Auth0.
- [**Deploy & Activate Paid Self-Hosted JoobQUI**](how-to/deploy-licensed-self-hosted.md) — Purchase a self-hosted subscription in SaaS, register your HTTPS origin, and deploy `joobqui-selfhosted` with Docker Compose or Fly.io.

---

## 📖 Reference — *Look Up the Facts*

Need an exact environment variable name, CLI flag, Crystal method signature, or webhook header?

- [**Console Pages & Role Permissions Matrix**](reference/console-and-rbac-matrix.md) — All 15 console destinations, required roles (`viewer`, `operator`, `admin`), session-only rules, and SaaS vs. Self-Hosted capability comparison.
- [**Configuration & Environment Variables**](reference/configuration-and-env-vars.md) — Complete lookup tables for all `JOOBQUI_*`, `REDIS_*`, `SMTP_*`, and `DATABASE_URL` settings, plus `config/joobq.production.yml`.
- [**CLI Commands & Crystal Worker SDK Reference**](reference/cli-and-worker-sdk.md) — Exact syntax for `bin/joobqui`, `bin/joobqui-selfhosted`, `bin/joobqui-agent`, `bin/joobqui-worker`, and Crystal classes (`JoobQ::Job`, `JoobQPro::Workflows::DSL`, `JobRegistryPublisher`, `OperationsPublisher`).
- [**HTTP API, WebSockets, Metrics & Signed Webhooks**](reference/api-and-webhooks.md) — Scoped SaaS (`/v1/environments/:id/...`) and `/api/v1` endpoints, error codes, Prometheus `/metrics` series, and HMAC-SHA-256 webhook verification in Crystal and Node.js.
  - For the exhaustive route-by-route wire schema, see [`frontend/docs/api-contract.md`](../frontend/docs/api-contract.md).

---

## 💡 Explanation — *Understand How & Why*

Curious about the design decisions and guarantees behind JoobQUI?

- [**Architecture & Deployment Models**](explanation/architecture-and-deployment-models.md) — How PostgreSQL and Redis split responsibilities, how the SaaS Control Plane, Private Operations Agent, and Licensed Self-Hosted server fit together, and how Redis leader leases enable multi-instance High Availability.
- [**Durable Workflows, Event History, and Sagas**](explanation/workflow-execution-and-sagas.md) — How deterministic event sourcing works in `joobq-pro`, why the console can scrub backwards in time, how Saga compensation unwinds failed runs, and why build pinning prevents non-deterministic crashes.
- [**Security Model, Zero-Trust Grants, and Data Governance**](explanation/security-audit-and-redaction.md) — Why JoobQUI masks secret-looking keys by substring *and* supports field-level encryption, how 30-second signed operations grants protect your private network, and why critical mutations fail closed if the audit intent row cannot be written.

---

## 🧰 Operator & Engineering Runbooks

Looking for low-level infrastructure runbooks and release engineering notes?

- [**Operations Runbook (`OPERATIONS.md`)**](../OPERATIONS.md) — Backup and restore procedures, Redis/PostgreSQL disaster recovery, secret rotation effects, retention mechanics, and incident checklists.
- [**Local Development Stack**](local-development.md) — Running the single-console HTTPS stack locally with `script/dev`.
- [**Private Operations Services**](operations-services.md) — Provisioning `bin/joobqui-agent` next to customer workers.
- [**Hosted Tenant Operations**](tenant-operations.md) — Direct-Redis tenant operations, Lua script bounds, and Redis ACL requirements.
- [**Paid Self-Hosted Deployment**](paid-self-hosted.md) — Stripe licensing, shared sign-in enforcement, and deployment rotation.
- [**Control-Plane Operations**](control-plane-operations.md) — SaaS control-plane database setup, key rings, and bootstrapping.
