---
description: >-
  Authoritative lookup tables for console permissions, environment variables,
  CLI commands, worker SDKs, Prometheus metrics, and signed webhooks.
icon: book-open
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

# 📖 Reference

Need an exact environment variable name, CLI flag, Crystal method signature, Prometheus metric series, or webhook verification snippet? Pick a reference guide below:

<table data-view="cards">
  <thead>
    <tr>
      <th>Reference</th>
      <th>Contents</th>
      <th data-card-target data-type="content-ref">Open Reference</th>
    </tr>
  </thead>
  <tbody>
    <tr>
      <td><strong>Console Pages & Role Permissions Matrix</strong></td>
      <td>All 16 console pages, minimum roles (<code>viewer</code>, <code>operator</code>, <code>admin</code>), public routes, and session-only restrictions.</td>
      <td><a href="console-and-rbac-matrix.md">console-and-rbac-matrix.md</a></td>
    </tr>
    <tr>
      <td><strong>Configuration & Environment Variables</strong></td>
      <td>Complete tables of all <code>JOOBQUI_*</code>, <code>REDIS_*</code>, <code>SMTP_*</code>, and <code>DATABASE_URL</code> variables, <code>_FILE</code> secrets, and an example <code>joobq.yml</code>.</td>
      <td><a href="configuration-and-env-vars.md">configuration-and-env-vars.md</a></td>
    </tr>
    <tr>
      <td><strong>Polyglot Worker SDKs & Unified DSL</strong></td>
      <td>Jobs and workers in Crystal and the eight SDK languages, the workflow nodes and the application context.</td>
      <td><a href="worker-sdk.md">worker-sdk.md</a></td>
    </tr>
    <tr>
      <td><strong>CLI Commands & Host Binaries</strong></td>
      <td>How <code>joobqui-selfhosted</code> runs (server, <code>--worker</code>, <code>migrate</code>, <code>doctor</code>) and every command-line task.</td>
      <td><a href="cli-commands.md">cli-commands.md</a></td>
    </tr>
    <tr>
      <td><strong>HTTP API, WebSockets, Metrics & Webhooks</strong></td>
      <td>Base URLs, error codes, WebSocket stream events, Prometheus <code>/metrics</code> series, and <code>X-JoobQUI-Signature</code> verification in nine languages, and the route tables.</td>
      <td><a href="api-and-webhooks.md">api-and-webhooks.md</a></td>
    </tr>
  </tbody>
</table>
