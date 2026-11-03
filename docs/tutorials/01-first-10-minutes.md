---
description: >-
  Spin up a live JoobQUI environment on your machine, watch real-time WebSocket
  telemetry, pause and resize a queue, and rescue a failed job from the Dead
  Letter Queue.
icon: rocket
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

# 1. Your First 10 Minutes with JoobQUI

Welcome aboard! In this 10-minute guided tour, you will launch a live JoobQUI environment on your machine, watch real-time background job telemetry flow over WebSockets, pause and tune a live queue, and rescue a failed job from the **Dead Letter Queue (DLQ)**.

By the end of this tutorial, you'll know your way around the operator console and understand the complete lifecycle of a JoobQ job.

```mermaid
stateDiagram-v2
    direction LR
    [*] --> Waiting: Job Enqueued
    Waiting --> Processing: Worker Claims Job
    Processing --> Completed: perform succeeds
    Processing --> Retrying: perform raises error
    Retrying --> Processing: Backoff timer fires
    Retrying --> DeadLetter: Retries exhausted
    DeadLetter --> Waiting: Operator clicks Redrive 🚀
    Completed --> [*]
```

---

## Prerequisites

Make sure you have the local development prerequisites installed:
- **Crystal 1.22.2** (`shards install` completed in the repo root)
- **PostgreSQL** running locally on `localhost:5432`
- **Redis** (`redis-server` and `redis-cli` on your `PATH`)
- **Node.js 20.19+ / 22.12+** and **pnpm** (`cd frontend && pnpm install --frozen-lockfile`)
- **OpenSSL** and **Python 3**

---

## Step-by-Step Walkthrough

{% stepper %}
{% step %}
### Launch the Local Stack

From the root of the repository, run the single-command launcher:

{% code title="Terminal" %}
```sh
script/dev
```
{% endcode %}

Grab a sip of coffee while `script/dev` builds the SaaS console, starts an isolated Redis on port `6392`, provisions your local PostgreSQL databases, and spins up:
1. **The SaaS Console** at `https://localhost:4443/ui/`
2. **The Private Operations Service** (`joobqui-agent`) at `https://localhost:4445`
3. **Sample Queue & Workflow Workers** generating realistic background traffic (`TestJob` every 10 seconds and `FailJob` every 30 seconds)

In another terminal, read your generated local developer password:

{% code title="Terminal" %}
```sh
cat secrets/local-development/password
```
{% endcode %}

Now open **https://localhost:4443/ui/** in your browser (accept the local self-signed certificate warning, or trust `secrets/local-development/ca.pem`) and sign in with:
- **Email**: `developer@example.test`
- **Password**: *(the password printed above)*

{% hint style="success" %}
Notice the green **Live** indicator in the top navigation bar. That means your browser is connected to the WebSocket event stream and receiving sub-second updates from the workers—no page refreshes required!
{% endhint %}
{% endstep %}

{% step %}
### Watch Live Telemetry on the Overview Page

When you land on **Overview** (`/ui/`), you are looking at the pulse of your selected environment:

1. **Live KPIs**: Watch the **Processed**, **Queue Depth**, and **Dead Letters** counters tick upward as `TestJob` and `FailJob` run in the background.
2. **Latency Percentiles**: Check the **p50**, **p95**, and **p99** execution latency cards.
3. **Time Window Selector**: Switch the time window in the top-right corner from **5m** to **15m** or **1h** to see historical throughput trends.
4. **Queue Filter**: Filter the dashboard to just the `test` queue, then switch back to **All queues**.
{% endstep %}

{% step %}
### Pause, Resize, and Resume a Queue

Suppose a downstream API is having a bad day and you want to stop workers from picking up new jobs on the `test` queue without losing any enqueued work.

1. Click **Queues** in the left sidebar (`/ui/queues`).
2. Locate the **`test`** queue row. You'll see its current depth, throughput, worker concurrency (`3`), and status (`Active`).
3. Click **Pause** on the `test` queue.
   - **What just happened?** The status badge flips to **Paused**, and every worker process immediately stops claiming new jobs from `test`. Any job already in flight finishes normally, and newly scheduled `TestJob` instances wait safely in Redis.
4. While the queue is paused, change its **Concurrency** from `3` to `5` and save.
5. Click **Resume** on the `test` queue.
   - Watch the waiting jobs drain immediately at the new concurrency!

{% hint style="info" %}
Every action you just took—pausing, changing concurrency, and resuming—was automatically recorded in the tamper-evident **Audit Log** with your email, role, timestamp, and request ID.
{% endhint %}
{% endstep %}

{% step %}
### Inspect Jobs and Secret Masking

Let's peek inside the jobs flowing through your queues:

1. Click **Jobs** in the left sidebar (`/ui/jobs`).
2. Switch between the **Waiting**, **Delayed**, **Retrying**, and **Running** tabs, or use the queue dropdown to filter by `test` or `fail`.
3. Click on any job row to open its **Job Detail** view.
4. Look at the **Payload** JSON panel:
   - Regular fields (like `email` or `template`) are displayed clearly.
   - Any argument whose key name looks like a secret (such as `password`, `api_key`, `token`, or `authorization`) is automatically redacted as `"[REDACTED]"` before it ever leaves the server.
   - Fields encrypted at rest with `encrypted_property` appear as `"[encrypted]"`.
{% endstep %}

{% step %}
### Rescue a Failed Job from the Dead Letter Queue

Remember `FailJob`? Every 30 seconds, the sample schedule enqueues a job designed to fail. Once a job exhausts its configured retries, JoobQ moves it to the **Dead Letter Queue (DLQ)** so it doesn't block healthy work.

Let's triage and re-drive one:

1. Click **Dead Letters** in the left sidebar (`/ui/dlq`).
2. You'll see failed `FailJob` entries listed with their queue name (`fail`), error message, failure timestamp, and retry count.
3. Click on a dead-letter entry to inspect its full error details and payload.
4. Select one (or tick several checkboxes to reveal the **Bulk Action Bar**) and click **Re-drive**.
   - **What just happened?** JoobQUI atomically removed the job from the Dead Letter set, reset its retry counter, cleared the old error, and pushed it back onto the `fail` queue for another run.
5. Try clicking **Export CSV** or **Export JSON** in the top right of the Dead Letters page. You'll get an instant download of dead-letter metadata (up to 10,000 rows, with payloads excluded from CSVs for data safety).
{% endstep %}

{% step %}
### Check Your Audit Trail

Finally, let's verify that your operational footprint is accounted for:

1. Click **Audit** in the left sidebar (`/ui/audit`).
2. You'll see a chronological record of your sign-in, queue pause, concurrency update, queue resume, and dead-letter re-drive.
{% endstep %}
{% endstepper %}

---

## 🎉 You Did It! Where to Next?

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
      <td><strong>Tutorial 2: Your First Durable Workflow</strong></td>
      <td>Orchestrate multi-step pipelines with human approvals, Time-Travel debugging, and automatic Saga rollbacks.</td>
      <td><a href="02-your-first-durable-workflow.md">02-your-first-durable-workflow.md</a></td>
    </tr>
    <tr>
      <td><strong>How to Connect Your Environment</strong></td>
      <td>Wire up your own Crystal workers and Redis to the JoobQUI SaaS Console.</td>
      <td><a href="../how-to/connect-your-environment.md">connect-your-environment.md</a></td>
    </tr>
  </tbody>
</table>
