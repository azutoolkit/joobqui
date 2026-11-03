---
description: >-
  Run an e-commerce Order Fulfilment workflow in joobq-pro, send a human
  approval signal, watch Saga compensation unwind, and scrub the Time-Travel
  history slider.
icon: diagram-project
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

# 2. Build & Operate Your First Durable Workflow

Single background jobs are great for fire-and-forget work like sending a welcome email. But what happens when a business process spans multiple services, waits for a human manager's approval, and has to undo earlier steps if the final step fails?

Enter **joobq-pro durable workflows**—and JoobQUI's interactive workflow studio.

In this tutorial, you will explore a real e-commerce **Order Fulfilment** workflow written in Crystal, start a live run from the console, send an external approval signal to unstick it, trigger a deliberate warehouse failure to watch automatic **Saga compensation** unwind the order, and scrub backwards through time using the **Time-Travel** history slider.

---

## How the Order Fulfilment Workflow Works

The sample worker started by `script/dev` registers a workflow named `order-fulfilment`. Here is the complete blueprint:

{% code title="src/workflows/demo/order_fulfilment.cr" lineNumbers="true" %}
```crystal
module JoobQUI::Demo
  extend JoobQPro::Workflows::DSL

  def self.order_fulfilment : JoobQPro::Workflows::Blueprint
    workflow "order-fulfilment" do
      order = {order: input(:order), amount: input(:amount), fault: input(:fault)}
      query "progress", ref("steps")

      # Step 1: Reserve inventory (if a later step fails, ReleaseInventory runs)
      step "reserve_inventory", ReserveInventory,
        input: order,
        compensate: compensation(ReleaseInventory)

      # Step 2: Charge card (retries up to 3 times; if a later step fails, RefundCard runs)
      step "charge_card", ChargeCard,
        input: order,
        retry: retry_policy(attempts: 3, initial: 1500.milliseconds),
        compensate: compensation(RefundCard)

      # Step 3: Pause and wait up to 10 minutes for a human manager's "approve" signal
      wait_for "manager_approval", signal: "approve", timeout: 10.minutes

      # Step 4: Pack the items at the warehouse
      step "pack_items", PackItems, input: order

      # Step 5: Brief cool-down timer before notifying the customer
      timer "cool_down", for: 2.seconds

      # Step 6: Send confirmation notification
      step "notify_customer", NotifyCustomer, input: order
    end
  end
end
```
{% endcode %}

```mermaid
sequenceDiagram
    autonumber
    actor Op as Operator (Console)
    participant WF as order-fulfilment Run
    participant W as Activity Workers

    Op->>WF: Start {"order": "ord-42", "amount": 250}
    WF->>W: Step 1: reserve_inventory
    W-->>WF: {"reservation": "res-ord-42"}
    WF->>W: Step 2: charge_card
    W-->>WF: {"charge": "ch-ord-42-1", "amount": 250}
    Note over WF: ⏸️ Waiting at manager_approval (signal: "approve")
    Op->>WF: Send Signal "approve" {"by": "alex"}
    WF->>W: Step 4: pack_items
    W-->>WF: "packed"
    Note over WF: ⏲️ Timer cool_down (2s)
    WF->>W: Step 6: notify_customer
    W-->>WF: "notified ord-42"
    WF-->>Op: ✅ Run Completed!
```

---

## Step-by-Step Walkthrough

{% stepper %}
{% step %}
### Start a Happy-Path Order Run

Make sure your local stack (`script/dev`) is running and open **Workflows** (`/ui/workflows`) in the console.

1. Click **Start Workflow** (or **New Run**).
2. Select **`order-fulfilment`** as the workflow name.
3. Enter the following JSON input:
   {% code title="Workflow Input (JSON)" %}
   ```json
   {
     "order": "ord-42",
     "amount": 250,
     "fault": "charge"
   }
   ```
   {% endcode %}
   *(Passing `"fault": "charge"` tells `ChargeCard` to simulate a transient payment gateway timeout on attempt 1 so you can see automatic activity retries in action!)*
4. Click **Start** and open the new run's detail page.

Within a couple of seconds, watch the workflow graph nodes transition in real time:
- **`reserve_inventory`** turns green (`Completed`).
- **`charge_card`** fails on attempt `1` (`payment gateway timed out`), waits `1.5s`, retries automatically on attempt `2`, and turns green (`Completed`).
- **`manager_approval`** turns amber (`Waiting for signal: approve`).

{% hint style="info" %}
**Zero Idle Compute**: While the workflow waits at `manager_approval`, it is durably parked in Redis—consuming zero worker fibers or CPU!
{% endhint %}
{% endstep %}

{% step %}
### Send the Manager Approval Signal

Your order is waiting for a manager's green light. Let's approve it right from the console:

1. On the run's detail page, click **Send Signal**.
2. Set the **Signal Name** to `approve`.
3. Set the **Payload** to:
   {% code title="Signal Payload (JSON)" %}
   ```json
   {
     "approved_by": "alex@example.test",
     "note": "VIP customer, ship express"
   }
   ```
   {% endcode %}
4. Submit the signal.

Watch what happens immediately on the graph:
- `manager_approval` completes!
- `pack_items` runs and completes (`"packed"`).
- `cool_down` counts down for 2 seconds (`TimerFired`).
- `notify_customer` runs and completes (`"notified ord-42"`).
- The overall workflow status badge changes to **Completed**.
{% endstep %}

{% step %}
### Trigger a Warehouse Failure & Watch Saga Compensation

Now let's see what happens when everything goes right up through payment and manager approval, but the warehouse discovers the item is out of stock (`NonRetryableError`). We certainly don't want to keep the customer's money or hold the inventory reservation!

```mermaid
flowchart LR
    subgraph Forward["1. Forward Execution"]
        R1["reserve_inventory ✅"] --> C1["charge_card ✅"]
        C1 --> A1["manager_approval ✅"]
        A1 --> P1["pack_items ❌<br/>(Out of stock!)"]
    end

    subgraph Saga["2. Reverse Saga Compensation"]
        P1 -.->|"Unwind in reverse"| C2["RefundCard 🔄<br/>(Undoes charge_card)"]
        C2 --> R2["ReleaseInventory 🔄<br/>(Undoes reserve_inventory)"]
    end
```

1. Return to **Workflows** (`/ui/workflows`) and start another **`order-fulfilment`** run with:
   {% code title="Workflow Input (JSON)" %}
   ```json
   {
     "order": "ord-99",
     "amount": 9900,
     "fault": "pack"
   }
   ```
   {% endcode %}
2. Once the run reaches **`manager_approval`**, send the **`approve`** signal just like before.
3. Watch the graph closely:
   - **`pack_items`** fails with `NonRetryableError: warehouse reported the item is out of stock`.
   - Because `pack_items` cannot be retried, the workflow enters the **Compensating** state!
   - The engine automatically walks backwards through every completed step that declared a `compensate:` handler—newest first:
     1. **`RefundCard`** runs first to refund the \$99.00 payment.
     2. **`ReleaseInventory`** runs second to return the item to available stock.
   - Once both compensations succeed, the run finishes cleanly with status **Failed (Compensated)**.
{% endstep %}

{% step %}
### Time-Travel Through the Event History

Every state change in a `joobq-pro` workflow is recorded as an immutable sequence of events (`WorkflowStarted`, `StepScheduled`, `StepStarted`, `StepCompleted`, `SignalReceived`, `StepFailed`, `CompensationStarted`, etc.).

1. Scroll down to the **Event History & Time Travel** section on your `ord-99` run page.
2. Drag the **Time Travel** scrubber slider backwards and forwards across the event sequence:
   - Drag it to right after `StepFailed` on `charge_card` (in `ord-42`) or `pack_items` (in `ord-99`).
   - Notice how the **Workflow Graph** and step state cards fold the event history *only up to your scrubbed position*, showing you the exact state of every step, input, output, and attempt counter at that millisecond in time!
{% endstep %}

{% step %}
### Bonus — Watch a Workflow Timeout (`ledger-close`)

Want to see what happens when a workflow takes longer than its overall deadline?

1. Start a new run of **`ledger-close`** with `{}`.
2. `ledger-close` has an overall `timeout: 2.seconds`, while its `reconcile_accounts` step takes 8 seconds.
3. After 2 seconds, watch the status transition to **Timing Out**, wait for the in-flight activity to finish, run the `ReopenBooks` compensation for 3 seconds (**Compensating**), and finish as **Timed Out**.
{% endstep %}
{% endstepper %}

---

## 🎉 What You Learned & Next Steps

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
      <td><strong>Tutorial 3: Schedules & Alerts</strong></td>
      <td>Put jobs and workflows on a recurring schedule and get alerted before queues back up.</td>
      <td><a href="03-schedules-and-alerts.md">03-schedules-and-alerts.md</a></td>
    </tr>
    <tr>
      <td><strong>How to Operate Workflows in Production</strong></td>
      <td>Search attributes, validated updates, cancellation scopes, bulk dry-run actions, and archive replay.</td>
      <td><a href="../how-to/operate-workflows-in-production.md">operate-workflows-in-production.md</a></td>
    </tr>
  </tbody>
</table>
