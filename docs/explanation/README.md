---
description: >-
  Understand the architecture, trade-offs, event-sourced workflow model, and
  zero-trust security guarantees behind JoobQUI.
icon: lightbulb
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

# 💡 Explanation

**Explanation** guides step back from individual tasks and flags to answer *"Why is JoobQUI designed this way, and how do the pieces work together under the hood?"*

<table data-view="cards">
  <thead>
    <tr>
      <th>Topic</th>
      <th>What It Explains</th>
      <th data-card-target data-type="content-ref">Read Guide</th>
    </tr>
  </thead>
  <tbody>
    <tr>
      <td><strong>Architecture & Deployment Models</strong></td>
      <td>Why PostgreSQL and Redis split state, how the SaaS Control Plane, Private Agent, and Self-Hosted products compare, and how Redis leader leases work.</td>
      <td><a href="architecture-and-deployment-models.md">architecture-and-deployment-models.md</a></td>
    </tr>
    <tr>
      <td><strong>Durable Workflows, Event History & Sagas</strong></td>
      <td>How deterministic event sourcing works in <code>joobq-pro</code>, why Time-Travel scrubbing is exact, and how Saga compensations and scopes behave.</td>
      <td><a href="workflow-execution-and-sagas.md">workflow-execution-and-sagas.md</a></td>
    </tr>
    <tr>
      <td><strong>Security Model, Zero-Trust Grants & Governance</strong></td>
      <td>Why secret-looking keys like <code>author</code> are masked, how 30-second signed operations grants work, fail-closed auditing, and SSRF protection.</td>
      <td><a href="security-audit-and-redaction.md">security-audit-and-redaction.md</a></td>
    </tr>
    <tr>
      <td><strong>How Workers Run Your Code</strong></td>
      <td>Why your handlers run in your own process, how SDK workers reach JoobQUI over outbound HTTPS, what at-least-once delivery and checkpoints mean for your code, and why the SDKs use the gateway.</td>
      <td><a href="how-workers-run-your-code.md">how-workers-run-your-code.md</a></td>
    </tr>
  </tbody>
</table>
