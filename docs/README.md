---
description: >-
  Your live operator console and mission control for JoobQ background job queues
  and joobq-pro durable workflows.
icon: compass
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

# Welcome to JoobQUI

**JoobQUI** is the real-time operator console and control plane for [JoobQ](https://github.com/azutoolkit/joobq) background job queues and [joobq-pro](https://github.com/azutoolkit/joobq-pro) durable workflows, built with Crystal and the Azu web framework.

Whether you are rescuing a failed dead-letter job at 2:00 AM, orchestrating multi-step Saga workflows with human-in-the-loop approvals, or rolling out a new worker build without dropping a single in-flight activity, this documentation is structured using the [Diátaxis framework](https://diataxis.fr/) to get you answers fast.

{% hint style="success" %}
**New to JoobQUI?** Jump straight into [**Tutorial 1: Your First 10 Minutes with JoobQUI**](tutorials/01-first-10-minutes.md) to launch the local stack and take the console for a spin!
{% endhint %}

---

## 🧭 Explore by Diátaxis Quadrant

<table data-view="cards">
  <thead>
    <tr>
      <th>Quadrant</th>
      <th>What You'll Find</th>
      <th data-card-target data-type="content-ref">Link</th>
    </tr>
  </thead>
  <tbody>
    <tr>
      <td><strong>🎓 Tutorials</strong></td>
      <td>Guided, hands-on lessons that take you from zero to operating queues, durable workflows, schedules, and alerts in your browser.</td>
      <td><a href="tutorials/README.md">Tutorials</a></td>
    </tr>
    <tr>
      <td><strong>🛠️ How-To Guides</strong></td>
      <td>Step-by-step recipes for connecting environments, triaging dead letters, rolling out worker builds, sealing job payloads, and configuring SSO/MFA.</td>
      <td><a href="how-to/README.md">How-To Guides</a></td>
    </tr>
    <tr>
      <td><strong>📖 Reference</strong></td>
      <td>Authoritative lookup tables for all 15 console pages, RBAC roles, environment variables, CLI commands, Crystal SDKs, and signed webhooks.</td>
      <td><a href="reference/README.md">Reference</a></td>
    </tr>
    <tr>
      <td><strong>💡 Explanation</strong></td>
      <td>Deep dives into how PostgreSQL and Redis split state, how deterministic workflow replay and Sagas work, and zero-trust security boundaries.</td>
      <td><a href="explanation/README.md">Explanation</a></td>
    </tr>
  </tbody>
</table>

---

## 🗺️ Visual Navigation Map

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

## ⚡ Quick Tracks by Role

{% tabs %}
{% tab title="👩‍💻 Application Developer" %}
Writing Crystal jobs and durable workflows? Start here:

1. [**Build & Operate Your First Durable Workflow**](tutorials/02-your-first-durable-workflow.md) — Learn the `JoobQPro::Workflows::DSL`, retries, `wait_for` signals, and Saga compensations.
2. [**Encrypt Sensitive Job Fields at Rest**](how-to/seal-sensitive-job-payloads.md) — Seal PII with `encrypted_property` and `JOOBQUI_PAYLOAD_KEYS`.
3. [**CLI Commands & Crystal Worker SDK Reference**](reference/cli-and-worker-sdk.md) — Exact signatures for `JoobQ::Job`, `JobRegistryPublisher`, and `OperationsPublisher`.
4. [**Durable Workflows, Event History & Sagas**](explanation/workflow-execution-and-sagas.md) — Understand deterministic replay and why Time-Travel debugging works.
{% endtab %}

{% tab title="🚒 On-Call Operator / SRE" %}
Responding to alerts, queue backlogs, or stuck workflows? Start here:

1. [**Your First 10 Minutes with JoobQUI**](tutorials/01-first-10-minutes.md) — Master queue pause/resume, concurrency tuning, and dead-letter recovery.
2. [**Triage, Redrive, and Export Dead Letters**](how-to/triage-and-redrive-dead-letters.md) — Safely recover failed jobs in bulk and export CSV/JSON incident reports.
3. [**Signal, Cancel, Replay, and Bulk-Manage Workflows**](how-to/operate-workflows-in-production.md) — Use search attributes, cancellation scopes, and bulk `dry_run` actions.
4. [**Roll Out Worker Builds Without Breaking In-Flight Runs**](how-to/zero-downtime-worker-builds.md) — Promote new worker builds and drain open runs cleanly.
{% endtab %}

{% tab title="🔐 Platform Administrator" %}
Connecting environments, configuring SSO/2FA, or deploying JoobQUI? Start here:

1. [**Connect Your Workers & Environment to the SaaS Console**](how-to/connect-your-environment.md) — Compare `joobqui-agent` (Private Operations Service) vs. Direct TLS/ACL Redis.
2. [**Set Up Roles, API Tokens, TOTP 2FA, and OIDC Single Sign-On**](how-to/configure-rbac-sso-and-mfa.md) — Configure `viewer`/`operator`/`admin` access, require MFA, and wire up Okta/Auth0/Google.
3. [**Deploy & Activate Paid Self-Hosted JoobQUI**](how-to/deploy-licensed-self-hosted.md) — Run `joobqui-selfhosted` in your own VPC with shared SaaS sign-in.
4. [**Configuration & Environment Variables**](reference/configuration-and-env-vars.md) — Complete lookup tables for all settings and `_FILE` secrets.
{% endtab %}
{% endtabs %}
