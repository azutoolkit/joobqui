---
description: >-
  Real-time operations, durable workflow orchestration, and background queue
  management for JoobQ & JoobQ Pro applications.
icon: hand-wave
---

# Introduction

**JoobQUI** is the operations console and control plane for **JoobQ** background queues and **JoobQ Pro** durable workflows. Write typed Crystal jobs and workflows in your application, enqueue them into your Redis instance, and use JoobQUI to observe, signal, redrive, schedule, and govern every execution in real time.

Use **JoobQ Core** with JoobQUI to inspect queues, monitor worker heartbeats, schedule recurring jobs, and redrive dead letters. Add **JoobQ Pro** when your business processes need multi-step workflow orchestration, external approval signals, durable timers, automatic Saga compensations, and zero-downtime worker build rollouts.

{% hint style="success" %}
**Your Infrastructure. Your Data. Your Control.** Your queues, job payloads, and workflow histories stay in **your own Redis and worker infrastructure**. Sensitive customer fields can be encrypted end-to-end inside your workers (`encrypted_property`) so JoobQUI never sees plaintext PII or secrets.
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
      <td>Understand how durable execution, deterministic replay, Sagas, and 30-second security grants work.</td>
      <td><a href="explanation/README.md">explanation/README.md</a></td>
    </tr>
    <tr>
      <td><strong>🔌 Connect Environment</strong></td>
      <td>Wire up your VPC via the Private Operations Agent or Direct TLS + Redis ACLs.</td>
      <td><a href="how-to/connect-your-environment.md">how-to/connect-your-environment.md</a></td>
    </tr>
    <tr>
      <td><strong>⚙️ Configuration</strong></td>
      <td>Configure Redis pools, payload encryption keys, OIDC SSO, and worker YAML settings.</td>
      <td><a href="reference/configuration-and-env-vars.md">reference/configuration-and-env-vars.md</a></td>
    </tr>
    <tr>
      <td><strong>💎 Worker SDK &amp; CLI</strong></td>
      <td>Look up every <code>JoobQ::Job</code> macro, <code>JoobQPro::Workflows::DSL</code> method, and CLI command.</td>
      <td><a href="reference/cli-and-worker-sdk.md">reference/cli-and-worker-sdk.md</a></td>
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
| **Run JoobQUI inside your own Kubernetes, ECS, or Fly.io VPC** | [Self-Hosted Setup](how-to/deploy-licensed-self-hosted.md) |

---

## How the pieces fit

Your application enqueues jobs and starts workflows in your Redis instance. Your Crystal workers execute those tasks and publish their schemas (`JobRegistryPublisher`). JoobQUI connects to your environment through either the **Private Operations Agent (`joobqui-agent`)** inside your VPC or a restricted **Direct TLS + Redis ACL** connection:

```mermaid
flowchart LR
    subgraph CustomerApp["1. Your Application & Workers"]
        App["Your App / APIs · Enqueues Jobs & Workflows"]
        Workers["Your Crystal Workers · Executes Tasks & Steps"]
        Redis[("Your Redis Instance · Queues & Event History")]
        App --> Redis
        Workers --> Redis
    end

    subgraph Connect["2. Zero-Trust Connection"]
        Agent["joobqui-agent (VPC) · or Direct TLS + ACLs"]
        Agent --> Redis
    end

    subgraph Console["3. JoobQUI Console & API"]
        UI["Web Console (/ui/) · REST API, Stream & Alerts"]
        UI -->|"Signed 30s Grants"| Agent
    end
```

---

## Core, Pro, and Platform together

| Need | Where to start |
| :--- | :--- |
| **Typed jobs, queues, concurrency controls, and dead-letter redrive** | [Quick Start](tutorials/01-first-10-minutes.md) · works with JoobQ Core |
| **Multi-step workflows, signals, synchronous updates, timers, and Sagas** | [First Workflow](tutorials/02-your-first-durable-workflow.md) & [Workflows & Sagas](explanation/workflow-execution-and-sagas.md) · JoobQ Pro |
| **Zero-downtime build promotion (`build_id`) and archive replay** | [Worker Builds](how-to/zero-downtime-worker-builds.md) & [Operate Workflows](how-to/operate-workflows-in-production.md) |
| **REST API (`/api/v1`), live WebSockets (`/api/v1/stream`), and `/metrics`** | [REST API & Webhooks](reference/api-and-webhooks.md) |
| **Role permissions (`viewer`, `operator`, `admin`) across every screen** | [Roles & Permissions](reference/console-and-rbac-matrix.md) |
| **Architecting & operating the JoobQUI SaaS & Self-Hosted platform itself** | [Monorepo & Local Dev](local-development.md) & [SaaS Control Plane](control-plane-operations.md) |
