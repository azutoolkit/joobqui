---
description: >-
  Real-time operations, durable workflow orchestration, and background queue
  management for JoobQ & JoobQ Pro applications.
icon: hand-wave
---

# Introduction

**JoobQUI** is the self-hosted operations console and SDK gateway for **JoobQ** background queues and **JoobQ Pro** durable workflows. Write typed jobs and workflows in Crystal, or in Python, TypeScript, Ruby, Go, Rust, Java, PHP, .NET or Elixir through the SDK gateway, enqueue them into your Redis instance, and use JoobQUI to observe, signal, redrive, schedule, and govern every execution in real time. Its licence comes from the JoobQ portal at app.joobq.io.

Use **JoobQ Core** with JoobQUI to inspect queues, monitor worker heartbeats, schedule recurring jobs, and redrive dead letters. Add **JoobQ Pro** (part of the same open-source `joobq` shard, loaded with `require "joobq/pro"`; no licence key) when your business processes need multi-step workflow orchestration, external approval signals, durable timers, automatic Saga compensations, and zero-downtime worker build rollouts.

{% hint style="success" %}
**Your Infrastructure. Your Data. Your Control.** Your queues, job payloads, and workflow histories stay in **your own Redis and worker infrastructure**. Crystal workers seal sensitive fields themselves (`encrypted_property`) and JoobQUI holds no key to open them; for SDK jobs the gateway seals the fields a job lists with `JOOBQUI_PAYLOAD_KEYS` before they reach Redis.
{% endhint %}

---

## Start here

<table data-view="cards">
  <thead>
    <tr>
      <th>Guide</th>
      <th>What you'll do</th>
      <th>Link</th>
    </tr>
  </thead>
  <tbody>
    <tr>
      <td><strong>🚀 Quick Start</strong></td>
      <td>Connect your Crystal app, enqueue your first background job, and recover a dead letter in 10 minutes.</td>
      <td><a href="tutorials/01-first-10-minutes.md">tutorials/01-first-10-minutes.md</a></td>
    </tr>
    <tr>
      <td><strong>🔄 First Workflow</strong></td>
      <td>Build an event-sourced order workflow with signals, timers, and automatic Saga compensation.</td>
      <td><a href="tutorials/02-your-first-durable-workflow.md">tutorials/02-your-first-durable-workflow.md</a></td>
    </tr>
    <tr>
      <td><strong>💡 Core Concepts</strong></td>
      <td>Understand how the SDK gateway runs your code, and how JoobQUI audits and redacts what it shows.</td>
      <td><a href="explanation/README.md">explanation/README.md</a></td>
    </tr>
    <tr>
      <td><strong>🔌 Connect SDK Workers</strong></td>
      <td>Run a Python, TypeScript, Ruby, Go, Rust, Java, PHP, .NET or Elixir worker against your server's SDK gateway.</td>
      <td><a href="how-to/connect-your-environment.md">how-to/connect-your-environment.md</a></td>
    </tr>
    <tr>
      <td><strong>⚙️ Configuration</strong></td>
      <td>Configure Redis pools, payload encryption keys, OIDC SSO, and worker YAML settings.</td>
      <td><a href="reference/configuration-and-env-vars.md">reference/configuration-and-env-vars.md</a></td>
    </tr>
    <tr>
      <td><strong>💎 Worker SDKs & CLI</strong></td>
      <td>Explore the unified Job and Workflow DSL with side-by-side tabbed examples across all 9 languages.</td>
      <td><a href="reference/worker-sdk.md">reference/worker-sdk.md</a></td>
    </tr>
  </tbody>
</table>

---

## Build, operate, deploy

| Your next step | Start here |
| :--- | :--- |
| **Automate cron jobs and catch queue anomalies early** | [Schedules & Alerts](tutorials/03-schedules-and-alerts.md) |
| **Send signals, updates, cancel scopes, or replay archived runs** | [Operate Workflows](how-to/operate-workflows-in-production.md) |
| **Roll out new worker code without breaking in-flight workflows** | [Worker Builds](how-to/zero-downtime-worker-builds.md) |
| **Seal PII and secrets with AES-256-GCM before they reach Redis** | [Payload Encryption](how-to/seal-sensitive-job-payloads.md) |
| **Pause a failing queue and bulk-redrive dead letters** | [Dead Letters (DLQ)](how-to/triage-and-redrive-dead-letters.md) |
| **Set up Okta / Auth0 OIDC SSO, 2FA, and scoped API tokens** | [SSO, 2FA & RBAC](how-to/configure-rbac-sso-and-mfa.md) |
| **Run JoobQUI on your own servers with Docker Compose** | [Self-Hosted Setup](how-to/deploy-licensed-self-hosted.md) |

---

## How the pieces fit

Your application enqueues jobs and starts workflows in your Redis instance. Crystal workers run them with the `joobq` shard (JoobQ Pro is part of it), against Redis directly. Workers in the other nine languages never connect to Redis: they long-poll the SDK gateway of your self-hosted JoobQUI server over HTTPS, and the server reads and writes your Redis for them (its workflow engine conducts their workflows step by step). The server checks in with the licence portal every 15 minutes:

```mermaid
flowchart LR
    subgraph CustomerApp["1. Your Application & Workers"]
        App["Your App / APIs · Enqueues Jobs & Workflows"]
        Crystal["Crystal Workers · JoobQ & JoobQ Pro"]
        Sdk["SDK Workers · 9 languages"]
    end

    subgraph Server["2. Your Self-Hosted JoobQUI"]
        Gateway["SDK Gateway · /api/v1/sdk"]
        UI["Web Console (/ui/) · REST API, Stream & Alerts"]
    end

    Redis[("Your Redis · Queues & Event History")]
    Portal["JoobQ Portal · app.joobq.io"]

    App --> Redis
    Crystal --> Redis
    Sdk -->|"HTTPS long poll"| Gateway
    Gateway --> Redis
    UI --> Redis
    UI -->|"Licence heartbeat"| Portal
```

---

## Core, Pro, and Platform together

| Need | Where to start |
| :--- | :--- |
| **Typed jobs, queues, concurrency controls, and dead-letter redrive** | [Quick Start](tutorials/01-first-10-minutes.md) · works with JoobQ Core |
| **Multi-step workflows, signals, timers, child workflows, and Sagas** | [First Workflow](tutorials/02-your-first-durable-workflow.md) & [Workflows and sagas](https://www.joobq.io/docs/develop/workflows/) · JoobQ Pro |
| **Zero-downtime build promotion (`build_id`) and archive replay** | [Worker Builds](how-to/zero-downtime-worker-builds.md) & [Operate Workflows](how-to/operate-workflows-in-production.md) |
| **REST API (`/api/v1`), live WebSockets (`/api/v1/stream`), and `/metrics`** | [REST API & Webhooks](reference/api-and-webhooks.md) |
| **Role permissions (`viewer`, `operator`, `admin`) across every screen** | [Roles & Permissions](reference/console-and-rbac-matrix.md) |
| **Architecting & operating the JoobQUI SaaS & Self-Hosted platform itself** | [Monorepo & Local Dev](local-development.md) & [SaaS Control Plane](control-plane-operations.md) |
