---
description: >-
  Trigger cron and interval schedules on demand, configure overlap-aware
  workflow schedules, and set up threshold alert rules.
icon: clock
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

# 3. Automate Schedules & Catch Trouble Early

Nobody wants to wake up at 3:00 AM to manually enqueue a daily billing job—or find out from a customer that a queue has been backed up for two hours.

In this tutorial, you will take control of **Schedules** (both JoobQ recurring jobs and `joobq-pro` workflow schedules) and configure an **Alert Rule** that watches your queue metrics and notifies your team when thresholds are crossed.

```mermaid
flowchart LR
    subgraph Automation["🗓️ Schedules"]
        Cron["Cron / Interval Tick"] -->|"Claimed once in Redis"| Enqueue["Enqueue Job or Start Workflow"]
    end

    subgraph Execution["⚙️ Workers & Redis"]
        Enqueue --> Queue["Queue / Workflow Engine"]
        Queue --> Metrics["Live Telemetry & Counters"]
    end

    subgraph Alerting["🔔 Alerts"]
        Metrics -->|"Evaluated against thresholds"| Rule["Alert Rule Fires 🚨"]
        Rule -->|"Operator investigates"| Ack["Acknowledge in Console"]
        Rule -->|"Optional Channels"| Notify["Slack / PagerDuty / Email / Webhook"]
    end
```

---

## Step-by-Step Walkthrough

{% stepper %}
{% step %}
### Operate JoobQ Job Schedules

JoobQ lets you define both wall-clock **cron schedules** (with explicit timezones) and **recurring interval jobs** in your YAML configuration. When you run `script/dev`, two sample schedules are already ticking in `tmp/console-dev/joobq.yml`:
- `TestJob` runs every `10 seconds` on the `test` queue.
- `FailJob` runs every `30 seconds` on the `fail` queue.

Let's operate them from the console:

1. Open **Schedules** (`/ui/schedules`) in the left sidebar.
2. You'll see each configured schedule along with:
   - Its **cron pattern** or **interval** and **timezone**.
   - The **last run** timestamp and outcome.
   - The **next 5 upcoming run times** calculated in the schedule's timezone.
3. Click **Pause** on the `FailJob` schedule.
   - **What happens when a schedule is paused?** The paused state is saved in Redis (`joobqui:schedules:*`). While paused, workers skip its ticks—and when you resume it later, it resumes cleanly from the next future tick without flooding your queue with "missed" runs!
4. Click **Run Now** on the `TestJob` schedule.
   - JoobQUI immediately enqueues a fresh `TestJob` onto the `test` queue outside its normal 10-second cadence.
5. Click **Resume** on the `FailJob` schedule so we have some error traffic for Step 3.

{% hint style="info" %}
**Two kinds of schedules in JoobQUI**:
- **Schedules (`/ui/schedules`)** are defined in `joobq.yml` and enqueue standard `JoobQ::Job` structs.
- **Workflow Schedules (`/ui/workflow-schedules`)** are stored dynamically in Redis and start `joobq-pro` durable workflows with overlap policies (`skip`, `buffer_one`, `cancel_previous`, `allow_all`) and backfill support.
{% endhint %}
{% endstep %}

{% step %}
### Explore Workflow Schedules

Let's look at how durable workflows are scheduled:

1. Click **Workflow schedules** (`/ui/workflow-schedules`) in the left sidebar.
2. Here you can inspect (and, via the Private Operations Service or self-hosted API, create and trigger) recurring workflow schedules such as running `ledger-close` at the end of every business day (`0 18 * * 1-5` in `America/New_York`).
3. Unlike simple job crons, a workflow schedule tracks the **currently running workflow instance** it started:
   - If yesterday's run is still open when today's tick arrives, an overlap policy of **`skip`** safely skips the new start, while **`cancel_previous`** cancels the stuck run (triggering its Saga compensations) before starting the new one!
{% endstep %}

{% step %}
### Create an Alert Rule & Acknowledge a Firing Alert

Now let's make sure JoobQUI taps us on the shoulder whenever dead letters pile up or a queue backs up.

1. Click **Alerts** (`/ui/alerts`) in the left sidebar.
2. Click **Create Rule** (or **New Alert Rule**).
3. Configure a low threshold so we can watch the alert fire right away in our local environment:
   - **Name**: `Dead letters accumulating`
   - **Metric**: Dead-letter count (or Queue backlog)
   - **Threshold**: `1` (fires as soon as 1 or more dead letters are present)
4. Save the rule.

Within a minute (as `FailJob` lands in the Dead Letter Queue and the alert evaluator ticks):
- The rule status transitions to **Firing** 🚨.
- On the Private Operations Service or Self-Hosted console, click **Acknowledge** on the firing alert to let your teammates know you are investigating—and optionally attach Notification Channels (**Email**, **Slack**, **PagerDuty**, or **HMAC-signed Webhooks**) under the **Channels** tab so alerts page your team automatically.
{% endstep %}
{% endstepper %}

---

## 🎉 Tutorials Complete! Where to Next?

<table data-view="cards">
  <thead>
    <tr>
      <th>Next Step</th>
      <th>Description</th>
      <th data-card-target data-type="content-ref">Link</th>
    </tr>
  </thead>
  <tbody>
    <tr>
      <td><strong>Connect Your Environment</strong></td>
      <td>Wire up your own workers via <code>joobqui-agent</code> or Direct Redis.</td>
      <td><a href="../how-to/connect-your-environment.md">connect-your-environment.md</a></td>
    </tr>
    <tr>
      <td><strong>Zero-Downtime Worker Builds</strong></td>
      <td>Roll out new workflow versions safely with build compatibility sets.</td>
      <td><a href="../how-to/zero-downtime-worker-builds.md">zero-downtime-worker-builds.md</a></td>
    </tr>
    <tr>
      <td><strong>Architecture at a glance</strong></td>
      <td>Understand how PostgreSQL, Redis, and Redis leader leases fit together.</td>
      <td><a href="https://joobq-website.onrender.com/docs/explanation/application-architecture">Architecture at a glance</a></td>
    </tr>
  </tbody>
</table>
