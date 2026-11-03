---
description: >-
  Guided, hands-on lessons that take you from your first local launch to
  operating durable Saga workflows, schedules, and alerts.
icon: graduation-cap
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

# 🎓 Tutorials

Welcome to the **JoobQUI Tutorials**! Every tutorial in this section is a self-contained, hands-on journey designed to build your confidence by operating a live JoobQUI environment on your own machine.

{% hint style="info" %}
**Follow in Order**: Each tutorial builds on the local stack (`script/dev`) started in Tutorial 1 and takes about 10–15 minutes.
{% endhint %}

<table data-view="cards">
  <thead>
    <tr>
      <th>Tutorial</th>
      <th>What You'll Do</th>
      <th>Time</th>
      <th data-card-target data-type="content-ref">Start</th>
    </tr>
  </thead>
  <tbody>
    <tr>
      <td><strong>1. Your First 10 Minutes with JoobQUI</strong></td>
      <td>Spin up the local HTTPS stack, watch live WebSocket telemetry, pause and resize a queue, inspect masked payloads, and re-drive a Dead Letter job.</td>
      <td>⏱️ 10 min</td>
      <td><a href="01-first-10-minutes.md">01-first-10-minutes.md</a></td>
    </tr>
    <tr>
      <td><strong>2. Build & Operate a Durable Workflow</strong></td>
      <td>Run an e-commerce Order Fulfilment workflow in <code>joobq-pro</code>, send a human manager approval signal, watch Saga compensation unwind, and scrub the Time-Travel slider.</td>
      <td>⏱️ 15 min</td>
      <td><a href="02-your-first-durable-workflow.md">02-your-first-durable-workflow.md</a></td>
    </tr>
    <tr>
      <td><strong>3. Automate Schedules & Catch Trouble Early</strong></td>
      <td>Trigger YAML cron/interval schedules on demand, explore overlap-aware workflow schedules, and configure a threshold alert rule.</td>
      <td>⏱️ 10 min</td>
      <td><a href="03-schedules-and-alerts.md">03-schedules-and-alerts.md</a></td>
    </tr>
  </tbody>
</table>
