---
description: >-
  How deterministic event sourcing works in joobq-pro, why Time-Travel scrubbing
  is exact, how reverse Saga compensation unwinds failures, and when to use
  scopes and schedules.
icon: bolt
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

# Durable Workflows, Event History & Sagas

What makes a **durable workflow** in `joobq-pro` different from chaining regular background jobs together? How can the JoobQUI console scrub backwards and forwards through time? And how does the engine guarantee that a failed multi-step order refunds the customer and releases inventory in the exact right order?

This page explains the execution model behind JoobQUI's workflow studio.

---

## 1. Event Sourcing & Deterministic Decisions

When a normal background job runs, its state lives on the call stack of a worker fiber. If the worker container restarts mid-method, that local state is gone.

A `joobq-pro` workflow turns that model inside out using **event sourcing**:

```mermaid
sequenceDiagram
    autonumber
    participant Store as Redis History Store
    participant Decider as Deterministic Decider
    participant Queue as Activity / Timer Queue
    participant Worker as Activity Worker

    Store->>Decider: Load History Events [1..N]<br/>(WorkflowStarted, StepCompleted, ...)
    Decider->>Decider: Fold events into State & compare with Blueprint
    Decider->>Store: Append Next Command Events<br/>(e.g., StepScheduled "charge_card")
    Store->>Queue: Enqueue Activity Task
    Queue->>Worker: Execute ChargeCard#perform
    Worker->>Store: Append StepCompleted (output: {"charge": "ch-1"})
    Note over Store,Decider: Next decision turn folds [1..N+2]!
```

1. **The History Log is the Source of Truth**: Every transition—starting the workflow, scheduling a step, starting an activity on a worker, completing a step with output JSON, firing a timer, or receiving a signal—is appended as a numbered `HistoryEvent` (`seq: 1, 2, 3, ...`).
2. **Zero Idle Compute**: While a workflow waits for a 10-minute approval signal (`wait_for`) or a 24-hour timer (`timer`), no fiber or thread is blocked sleeping in memory. The run sits as compact event state in Redis until the signal or timer arrives.
3. **Why Time-Travel Scrubbing Works in the Console**: Because a workflow's state at any moment is a pure function of `events[1..k]`, dragging the **Time Travel** slider in the JoobQUI console simply folds the event log up to sequence `k`. What you see on the graph isn't an approximation—it is the exact state the `Decider` saw at event `k`.

---

## 2. Sagas & Reverse Compensation

In distributed systems, you rarely have a single ACID database transaction spanning an inventory service, Stripe, and a warehouse API. Instead, `joobq-pro` uses the **Saga pattern**:

- Each forward `step` can declare a compensating activity (`compensate: compensation(RefundCard)`).
- If a later step fails with a non-retryable error (or exhausts its `retry_policy`), or if an operator **Cancels** the workflow (`POST /workflows/:id/cancel`) or the workflow **Times Out**:
  1. The engine waits for any currently executing activity to finish (bounded by its activity timeout).
  2. It walks **backwards** (newest completed step to oldest) through every step that succeeded and has a compensation attached.
  3. It executes each compensation activity in reverse order.

```mermaid
stateDiagram-v2
    direction TB
    [*] --> Running
    Running --> Completed: All steps succeed
    Running --> Cancelling: Operator cancels run
    Running --> TimingOut: Run exceeds timeout_ms
    Running --> Compensating: Step fails permanently
    Cancelling --> Compensating: In-flight activities settle
    TimingOut --> Compensating: In-flight activities settle
    Compensating --> Cancelled: Compensations finish (from cancel)
    Compensating --> TimedOut: Compensations finish (from timeout)
    Compensating --> Failed: Compensations finish (from step failure)
    Running --> Terminated: Operator terminates (skips compensation!)
```

{% hint style="warning" %}
**Cancel vs. Terminate**:
- **Cancel** is graceful: it unwinds completed work by running your Saga compensations before closing as `Cancelled`.
- **Terminate** is an emergency brake: it closes the workflow immediately as `Terminated` and **never** runs compensations.
{% endhint %}

---

## 3. Cancellation Scopes & Non-Cancellable Cleanup

Sometimes you don't want to cancel an entire workflow—only a parallel or optional branch (such as gift-wrapping an item or running an optional fraud enrichment check). Or conversely, you may have cleanup steps (such as closing a temporary ledger or releasing a distributed lock) that *must* run even when the workflow is cancelled or times out.

- **Cancellable Scope**: Groups steps under a named scope (`scope "gift_wrap"`). Calling `POST /workflows/:id/scopes/gift_wrap/cancel` waits for any running activity in `gift_wrap`, runs compensations *only* for completed steps inside `gift_wrap`, marks that scope `cancelled`, and lets the rest of the workflow proceed.
- **Non-Cancellable Scope (`non_cancellable`)**: Cleanup work that still executes when the workflow is cancelled, times out, or fails.

---

## 4. Two Kinds of Schedules: When to Use Which?

JoobQUI shows both **Schedules** (`/ui/schedules`) and **Workflow Schedules** (`/ui/workflow-schedules`). They solve different problems:

| Feature | JoobQ Job Schedules (`/ui/schedules`) | Workflow Schedules (`/ui/workflow-schedules`) |
| :--- | :--- | :--- |
| **Where Defined** | Static YAML (`config/joobq.production.yml` under `schedulers:`) | Dynamic Redis store (created via Console or `/api/v1/workflow-schedules`) |
| **What It Starts** | Enqueues a single `JoobQ::Job` onto a queue | Starts a multi-step `joobq-pro` workflow run |
| **Who Fires It** | `bin/joobqui-worker --worker` (first worker to claim the tick in Redis wins) | Workflow worker scheduler (or web process with `JOOBQUI_WORKFLOW_SCHEDULER=true`) holding `joobq_pro:wf:sched:leader` |
| **Overlap Policy** | None (fires on every tick unless paused) | Aware of open runs (`skip`, `buffer_one`, `cancel_previous`, `allow_all`) + Backfill support |

<details>
<summary><strong>How Daylight Saving Time (DST) is handled in YAML cron schedules</strong></summary>

Cron patterns in `config/joobq.production.yml` are evaluated as wall-clock time in their configured `timezone`:
- **Spring forward (missing hour)**: A cron scheduled during a skipped DST hour fires once, shifted forward by the DST gap.
- **Fall back (repeated hour)**: A daily cron scheduled during a repeated hour fires **once** (not twice), whereas an elapsed-time pattern with `*` or `*/1` in the hour field (such as `*/30 * * * *`) fires in both passes of the hour.

</details>
