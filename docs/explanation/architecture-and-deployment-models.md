---
description: >-
  Why JoobQUI splits state between PostgreSQL and Redis, how the three product
  topologies compare, and how Redis leader leases coordinate multi-instance High
  Availability.
icon: sitemap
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

# Architecture & Deployment Models

Why does JoobQUI use both PostgreSQL and Redis? How does one source tree produce a multi-tenant SaaS Control Plane, a headless Private Operations Agent, and a Licensed Self-Hosted console? And how do multiple web instances coordinate without stepping on each other?

This page explains the architectural design behind JoobQUI.

---

## 1. Two Stores, Two Jobs: PostgreSQL vs. Redis

A common temptation in Redis-backed job systems is to put *everything*—user accounts, API tokens, and audit logs—inside Redis alongside the queues. JoobQUI deliberately separates **durable governance state** from **high-throughput operational state**:

```mermaid
flowchart TB
    subgraph Governance["🐘 PostgreSQL (Durable Governance & Identity)"]
        Accounts["accounts & memberships<br/>(bcrypt, MFA, OIDC links, role locks)"]
        Tokens["tokens & authly_clients<br/>(SHA-256 hashes, expiry, revocation)"]
        Audit["audit_events / control_audit<br/>(Append-only compliance trail)"]
        Channels["notification_channels<br/>(AES-256-GCM sealed URLs & keys)"]
    end

    subgraph Runtime["⚡ Redis (High-Throughput Operational State)"]
        Queues["Queues, Delayed Jobs & Dead Letters<br/>(joobq:*)"]
        Workflows["Durable Workflows, Indexes & Builds<br/>(joobq_pro:wf:*)"]
        Schedules["Schedule State & Tick Claims<br/>(joobqui:schedules:*)"]
        Ephemeral["Session Revocations, Throttles & Leader Leases<br/>(joobqui:revoked:*, joobqui:lease:*)"]
    end

    App["JoobQUI Runtime (Crystal + Azu)"] --> Governance
    App --> Runtime
```

{% hint style="success" %}
**Why This Split Matters During an Incident**:
If your Redis cluster suffers a catastrophic failover or restarts without persistence:
- Your accounts, role assignments, API token revocations, notification channels, and compliance **audit trail in PostgreSQL remain 100% intact**.
- Even if Redis loses its `joobqui:revoked:*` session keys, deactivated accounts, erased users, and demoted roles are checked against PostgreSQL (`AccountStanding`, cached for at most 30 seconds), so revoked users stay locked out.
{% endhint %}

---

## 2. Three Products from One Codebase

JoobQUI compiles three distinct operational targets from one Crystal codebase (`shard.yml`), sharing the same Nuxt 4 single-page console (`/ui/`):

```mermaid
flowchart LR
    subgraph Topology1["1. SaaS + Private Operations Agent (Recommended)"]
        B1["Browser"] --> SaaS1["bin/joobqui<br/>(SaaS Control Plane)"]
        SaaS1 -->|"Signed 30s Grant"| Agent1["bin/joobqui-agent<br/>(Customer VPC)"]
        Agent1 --> R1[("Customer Redis & Archive")]
    end

    subgraph Topology2["2. SaaS + Direct TLS/ACL Redis"]
        B2["Browser"] --> SaaS2["bin/joobqui<br/>(SaaS Control Plane)"]
        SaaS2 -->|"Bounded Lua & ACLs"| R2[("Customer TLS Redis")]
    end

    subgraph Topology3["3. Licensed Self-Hosted"]
        B3["Browser"] --> SH["bin/joobqui-selfhosted<br/>(LicensedGate in Customer VPC)"]
        SH -->|"5s OAuth/License Check"| SaaS3["JoobQUI SaaS"]
        SH --> R3[("Customer Redis & Postgres")]
    end
```

{% tabs %}
{% tab title="☁️ 1. SaaS Control Plane (bin/joobqui)" %}
- Built from `src/control.cr` (`Dockerfile`).
- Hosts multi-tenant identity (`Authly`), organizations, environment directories, Stripe licensing, and central audit logs.
- **Never** loads or executes customer Crystal job or workflow code.
{% endtab %}

{% tab title="🛡️ 2. Private Operations Agent (bin/joobqui-agent)" %}
- Built from `src/operations_agent.cr` (`Dockerfile.agent`).
- Runs headless inside the customer's private network right next to `bin/joobqui-worker --worker` and the workflow workers.
- Exposes the full `/api/v1` engine behind `Operations::Gate`, which accepts *only* short-lived, cryptographic request grants signed by the SaaS Control Plane for that specific organization and environment.
{% endtab %}

{% tab title="🏠 3. Licensed Self-Hosted (bin/joobqui-selfhosted)" %}
- Built from `src/self_hosted.cr` (`Dockerfile.selfhosted`).
- Runs the complete `/ui/` console and `/api/v1` stack on customer infrastructure behind `Licensing::LicensedGate`, using first-party PKCE sign-in and active subscription verification against SaaS.
{% endtab %}
{% endtabs %}

---

## 3. Multi-Instance High Availability & Leader Leases

You can run multiple JoobQUI web replicas behind a load balancer out of the box:
- **Stateless Cookie Sessions**: Browser sessions live in encrypted, signed cookies (`Session::CookieStore`), while sign-out revocations and rate-limit counters are shared in Redis.
- **Leader Election via Redis Leases**: Certain background tasks must only execute on one instance at a time so your team doesn't receive duplicate Slack alerts or run overlapping retention passes. JoobQUI coordinates this with lightweight Redis leases (`SET key owner NX PX 30000`, renewed every 10 seconds):

| Redis Lease Key | Lease Duration | What the Leader Does |
| :--- | :--- | :--- |
| `joobqui:lease:alerts` | 30s (renewed every 10s) | Dispatches external alert notifications (Email, Slack, PagerDuty, Webhook). |
| `joobqui:lease:retention` | 30s (renewed every 10s) | Purges expired audit log rows from PostgreSQL once per day. |
| `joobqui:retention:lease` | Up to 5m per pass | Prunes expired dead letters and archives/prunes finished workflows in batches. |
| `joobq_pro:wf:sched:leader` | 10s (renewed every 1s) | Fires recurring `joobq-pro` workflow schedules without double-starting runs. |

{% hint style="info" %}
**Graceful Lease Handover**: When an instance receives `SIGINT` or `SIGTERM`, its shutdown hook stops background fibers and **immediately releases its leader leases** so a neighboring replica takes over without waiting for the 30-second TTL to expire.
{% endhint %}
