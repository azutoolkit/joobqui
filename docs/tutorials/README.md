---
description: >-
  Hands-on quickstarts for customers integrating JoobQUI into their applications
  — from your first background job to durable Saga workflows and production alerts.
icon: graduation-cap
---

# 🚀 Get Started with JoobQUI

Welcome to the **JoobQUI Get Started** series! Similar to Temporal's quickstarts, these three hands-on tutorials walk you through integrating **JoobQ** and **JoobQ Pro** into your own Crystal application and operating your queues and durable workflows through the **JoobQUI Console**.

{% hint style="info" %}
**Cloud or Local?** Every tutorial works identically whether you connect your local development Redis to **JoobQUI Cloud** or run the local JoobQUI console via Docker on `http://localhost:8080/ui/`.
{% endhint %}

---

## 🗺️ The 3-Part Customer Quickstart Track

<table data-view="cards">
  <thead>
    <tr>
      <th>Tutorial</th>
      <th>Time</th>
      <th>What You'll Build in Your App</th>
    </tr>
  </thead>
  <tbody>
    <tr>
      <td><strong>1. Quickstart: Connect Your App &amp; Run Your First Job</strong></td>
      <td><code>⏱️ 10 min</code></td>
      <td>Add <code>joobq</code> to your <code>shard.yml</code>, write a customer onboarding job, connect your environment to JoobQUI, and practice live dead-letter redrive. <a href="01-first-10-minutes.md">Start Tutorial 1 →</a></td>
    </tr>
    <tr>
      <td><strong>2. Build a Durable Workflow &amp; Saga in Your App</strong></td>
      <td><code>⏱️ 15 min</code></td>
      <td>Write an event-sourced order fulfillment workflow with <code>JoobQPro::Workflows::DSL</code>, send live external signals from your app, and watch automatic Saga compensation unwind a failed step. <a href="02-your-first-durable-workflow.md">Start Tutorial 2 →</a></td>
    </tr>
    <tr>
      <td><strong>3. Automate Schedules &amp; Production Alerting</strong></td>
      <td><code>⏱️ 10 min</code></td>
      <td>Schedule recurring cron jobs and workflows, configure threshold alert rules for queue latency and dead-letter spikes, and connect Slack/Webhook notifications. <a href="03-schedules-and-alerts.md">Start Tutorial 3 →</a></td>
    </tr>
  </tbody>
</table>
