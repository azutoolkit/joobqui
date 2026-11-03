---
description: >-
  Build invincible background jobs and durable, event-sourced workflows in your
  Crystal applications — and operate them in real time with JoobQUI.
icon: hand-wave
---

# 👋 Welcome to JoobQUI

Modern applications rely on asynchronous work that **cannot afford to silently fail**: charging a customer's card, provisioning cloud infrastructure, closing a financial ledger, or orchestrating a multi-step fulfillment pipeline across microservices.

**JoobQUI** is the mission-control platform for **JoobQ** background queues and **JoobQ Pro** durable workflows. Inspired by durable execution platforms like Temporal, JoobQUI pairs a lightweight, high-throughput **Crystal Worker SDK** inside your application with a real-time **Operations Console & API** — available as **JoobQUI Cloud (SaaS)** or **Self-Hosted inside your VPC**.

{% hint style="success" %}
**Your Infrastructure. Your Data. Your Control.** Whether you use JoobQUI Cloud or Self-Hosted, your queues, job payloads, and workflow histories live in **your own Redis and worker infrastructure**. Sensitive customer payloads can be encrypted end-to-end inside your application workers (`encrypted_property`) so JoobQUI never sees plaintext PII or secrets.
{% endhint %}

---

## 🧭 How Your Application Works with JoobQUI

When you integrate JoobQUI into your system, your architecture has three clean parts:

```mermaid
flowchart LR
    subgraph CustomerApp["1. Your Application & Workers (Your VPC / Cloud)"]
        App["Your Web App / APIs · Enqueues Jobs & Starts Workflows"]
        Workers["Your Crystal Worker Processes · Executes Jobs & Workflow Steps"]
        Redis[("Your Redis Instance · Queues, History & Schedules")]
        App --> Redis
        Workers --> Redis
    end

    subgraph Connect["2. Zero-Trust Connection"]
        Agent["Private Operations Agent (joobqui-agent) · or Direct TLS + Redis ACLs"]
        Agent --> Redis
    end

    subgraph Console["3. JoobQUI Console & API"]
        UI["Real-Time Web Console (/ui/) · REST API, WebSockets & Alerts"]
        UI -->|"Signed 30s Grants or TLS"| Agent
    end
```

1. **Your Application & Workers**: You write standard Crystal classes using `JoobQ::Job` for background jobs and `JoobQPro::Workflows::DSL` for durable multi-step workflows and Sagas. Your workers connect to your Redis instance, execute tasks, and publish their schemas automatically.
2. **Zero-Trust Environment Connection**: You connect your staging and production environments to JoobQUI either by running the lightweight `joobqui-agent` sidecar inside your private network (recommended) or by granting JoobQUI a restricted TLS + Redis ACL connection.
3. **JoobQUI Console & API**: Your engineering and SRE teams gain real-time visibility and operational control — live throughput telemetry, interactive workflow DAGs and timelines, one-click dead-letter redrive, workflow signals/updates, zero-downtime worker build promotion, cron schedules, and RBAC + OIDC SSO governance.

---

## 🗺️ Explore the Documentation

Our documentation is structured using the [Diátaxis framework](https://diataxis.fr/) so you can jump straight to what you need — whether you are a **Customer integrating JoobQUI** into your application or the **Creator operating the JoobQUI platform**:

```mermaid
flowchart TD
    Start["👋 What is your goal today?"]

    Start -->|"New to JoobQUI · Build & run your first app"| Tutorials["🚀 Get Started Tutorials · Hands-on quickstarts"]
    Start -->|"Integrate with your app · Solve a production task"| HowTo["🛠️ Develop & Integrate · Goal-oriented playbooks"]
    Start -->|"Understand how durable execution & security work"| Explanation["💡 Core Concepts · Architecture & mental models"]
    Start -->|"Look up SDK methods, API routes, CLI & env vars"| Reference["📖 Product Reference · SDK, API, CLI & RBAC specs"]
    Start -->|"Operate & maintain the JoobQUI platform itself"| Creator["🏗️ Creator Architecture · SaaS Control Plane & Internals"]

    Tutorials --> T1["01. Connect Your App & First Job"]
    Tutorials --> T2["02. Build a Durable Workflow & Saga"]
    Tutorials --> T3["03. Automate Schedules & Alerts"]

    HowTo --> H1["Connect Your Environment"]
    HowTo --> H2["Signals, Updates & Replay"]
    HowTo --> H3["Zero-Downtime Worker Builds"]
    HowTo --> H4["End-to-End Payload Encryption"]
    HowTo --> H5["Triage & Redrive Dead Letters"]
    HowTo --> H6["Team RBAC, OIDC SSO & 2FA"]
    HowTo --> H7["Deploy Self-Hosted in Your VPC"]
```

<table data-view="cards">
  <thead>
    <tr>
      <th>Section</th>
      <th>Audience</th>
      <th>What You'll Accomplish</th>
    </tr>
  </thead>
  <tbody>
    <tr>
      <td><strong>🚀 Get Started (Tutorials)</strong></td>
      <td><code>Customer · Developer</code></td>
      <td>Install the SDK in your Crystal app, run your first job and durable Saga workflow, and set up schedules and alerts in under 30 minutes. <a href="tutorials/README.md">Start the Quickstarts →</a></td>
    </tr>
    <tr>
      <td><strong>🛠️ Develop &amp; Integrate (How-To)</strong></td>
      <td><code>Customer · Dev &amp; SRE</code></td>
      <td>Connect your staging/prod environments, send workflow signals from your APIs, roll out worker builds with zero downtime, encrypt PII payloads, and configure OIDC SSO. <a href="how-to/README.md">Browse Integration Guides →</a></td>
    </tr>
    <tr>
      <td><strong>💡 Core Concepts (Explanation)</strong></td>
      <td><code>Customer · Architect</code></td>
      <td>Understand how JoobQUI's event-sourced Decider guarantees deterministic replay, how Saga compensations unwind partial failures, and how zero-trust 30s grants protect your VPC. <a href="explanation/README.md">Read Core Concepts →</a></td>
    </tr>
    <tr>
      <td><strong>📖 SDK, API &amp; Product Reference</strong></td>
      <td><code>Customer · All Roles</code></td>
      <td>Look up every <code>JoobQ::Job</code> macro, <code>JoobQPro::Workflows::DSL</code> method, REST/WebSocket endpoint, Prometheus metric, environment variable, and RBAC permission. <a href="reference/README.md">Open Product Reference →</a></td>
    </tr>
    <tr>
      <td><strong>🏗️ Creator &amp; Platform Architecture</strong></td>
      <td><code>Creator · Platform Maintainer</code></td>
      <td>Deep-dive into how the JoobQUI product itself is architected across its 3 binaries (<code>joobqui</code>, <code>joobqui-selfhosted</code>, <code>joobqui-agent</code>), dual CQL schemas, Authly OAuth/PKCE, and Stripe licensing engine. <a href="local-development.md">Open Creator Architecture →</a></td>
    </tr>
  </tbody>
</table>

---

## ⚡ Choose Your Path by Role

{% tabs %}
{% tab title="👩‍💻 Application Developer" %}
**You are building background jobs and durable workflows inside your application.**

1. **[Quickstart: Connect Your App & Run Your First Job](tutorials/01-first-10-minutes.md)** — Add `joobq` to your `shard.yml`, define a job, and watch it execute live in JoobQUI.
2. **[Build a Durable Workflow & Saga in Your App](tutorials/02-your-first-durable-workflow.md)** — Author a multi-step checkout workflow with `step`, `compensate`, `wait_for_signal`, and `sleep`.
3. **[Encrypt Sensitive Application Payloads](how-to/seal-sensitive-job-payloads.md)** — Seal customer PII/secrets with `encrypted_property` before they ever leave your worker process.
4. **[Crystal Worker SDK & CLI Reference](reference/cli-and-worker-sdk.md)** — Full reference for job macros, workflow DSL, search attributes, and worker publishers.
{% endtab %}

{% tab title="🚒 SRE / Platform Engineer" %}
**You are connecting customer environments, managing deployments, and responding to incidents.**

1. **[Connect Your Application & Redis Environment](how-to/connect-your-environment.md)** — Connect your VPC to JoobQUI Cloud via `joobqui-agent` or Direct TLS + Redis ACLs.
2. **[Version Workflows & Roll Out Worker Builds Safely](how-to/zero-downtime-worker-builds.md)** — Pin running workflows to their starting `build_id`, promote a new default build in CI/CD, and drain old workers cleanly.
3. **[Triage, Redrive & Export Dead-Letter Jobs](how-to/triage-and-redrive-dead-letters.md)** — Pause affected queues during downstream outages, inspect errors, and bulk-redrive recovered jobs.
4. **[Deploy Self-Hosted JoobQUI in Your VPC](how-to/deploy-licensed-self-hosted.md)** — Run `joobqui-selfhosted` on your own Kubernetes, ECS, or Fly.io cluster.
{% endtab %}

{% tab title="🔐 Security / Org Admin" %}
**You manage team access, single sign-on, compliance auditing, and data privacy.**

1. **[Configure Team RBAC, OIDC SSO, 2FA & API Tokens](how-to/configure-rbac-sso-and-mfa.md)** — Connect Okta/Auth0/Entra ID with group-to-role mapping, require 2FA for operators/admins, and issue scoped automation tokens.
2. **[Zero-Trust Security, Cryptographic Grants & Data Privacy](explanation/security-audit-and-redaction.md)** — How JoobQUI enforces 30-second single-use HMAC grants, automatic secret key masking, and critical audit intent logging.
3. **[Console Capabilities & RBAC Permissions Matrix](reference/console-and-rbac-matrix.md)** — Audit every route and console button against `viewer`, `operator`, and `admin` roles.
{% endtab %}

{% tab title="🏗️ JoobQUI Creator / Maintainer" %}
**You are developing, architecting, and operating the JoobQUI product itself.**

1. **[Product Monorepo & Local Multi-Stack Architecture](local-development.md)** — How one Crystal + Azu + CQL + Nuxt codebase builds all three product targets (`joobqui`, `joobqui-selfhosted`, `joobqui-agent`) and how to run the full multi-stack locally.
2. **[SaaS Control-Plane Architecture & Operations](control-plane-operations.md)** — Operating `src/control.cr`, Authly OAuth 2.0/OIDC/PKCE identity, Stripe billing webhooks, and `ControlPlane::CLI`.
3. **[Multi-Tenant Gateway, Fleet Telemetry & Redis Isolation](tenant-operations.md)** — How `OperationsGateway` and `TenantRedisPool` isolate tenant environments and proxy signed grants.
4. **[Private Operations Agent (`joobqui-agent`) Internals](operations-services.md)** & **[Self-Hosted Licensing Engine (`LicensedGate`)](paid-self-hosted.md)** — How the agent and self-hosted license gate verify cryptographic tokens at runtime.
{% endtab %}
{% endtabs %}
