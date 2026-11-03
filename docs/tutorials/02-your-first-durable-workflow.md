---
description: >-
  Author an event-sourced order fulfillment workflow in your Crystal application
  with steps, human approval signals, durable timers, and automatic Saga rollback.
icon: diagram-project
---

# 2. Build a Durable Workflow & Saga in Your App

A single background job is great for isolated tasks like sending an email. But what happens when a business process spans **multiple services, human approvals, durable timers, and financial side effects** that must be rolled back if a downstream step fails?

With **JoobQ Pro** and **JoobQUI**, you write durable workflows in plain Crystal using `JoobQPro::Workflows::DSL`. Every step's result is recorded in an append-only event log in Redis so your workflow can pause for days waiting on an external signal, survive worker restarts without re-running completed activities, and automatically execute **Saga compensations** in reverse order when a step fails.

```mermaid
sequenceDiagram
    autonumber
    actor App as Your Checkout Service / Operator
    participant WF as OrderFulfilmentWorkflow
    participant W as Your Activity Workers

    App->>WF: Start {"order_id": "ord-42", "amount": 250}
    WF->>W: Step 1: reserve_inventory
    W-->>WF: {"reservation": "res-ord-42"}
    WF->>W: Step 2: charge_card
    W-->>WF: {"charge": "ch-ord-42", "amount": 250}
    Note over WF: Paused at manager_approval (waiting for signal "approve")
    App->>WF: Send Signal "approve" {"approved_by": "alex@acme.io"}
    WF->>W: Step 4: pack_items
    W-->>WF: "packed"
    Note over WF: Durable Timer cool_down (2s)
    WF->>W: Step 6: notify_customer
    W-->>WF: "notified ord-42"
    WF-->>App: Workflow Run Completed
```

---

## 🛠️ Follow the Steps

{% stepper %}
{% step %}
### Define Activities & Saga Compensations in Your Application

Create `src/workflows/order_fulfilment_workflow.cr` in your application. Each activity step is a `JoobQPro::Workflows::ActivityJob`, and steps with external side effects (reserving inventory, charging a card) pair with a compensation activity that undoes the work if a later step fails:

{% code title="src/workflows/order_fulfilment_workflow.cr" lineNumbers="true" %}
```crystal
require "joobq_pro"

module Acme::Fulfilment
  struct ReserveInventory < JoobQPro::Workflows::ActivityJob
    @queue = "workflow-activities"
    def perform_step(state : Hash(String, JSON::Any)) : JSON::Any
      order_id = state["order_id"]?.try(&.as_s?) || "ord-1"
      JSON.parse(%({"reservation": "res-#{order_id}"}))
    end
  end

  struct ReleaseInventory < JoobQPro::Workflows::ActivityJob
    @queue = "workflow-activities"
    def perform_step(state : Hash(String, JSON::Any)) : JSON::Any
      JSON::Any.new("released-#{state["order_id"]?.try(&.as_s?) || "ord-1"}")
    end
  end

  struct ChargeCard < JoobQPro::Workflows::ActivityJob
    @queue = "workflow-activities"
    def perform_step(state : Hash(String, JSON::Any)) : JSON::Any
      amount = state["amount"]?.try(&.as_i64?) || 100_i64
      JSON.parse(%({"charge": "ch-#{state["order_id"]?.try(&.as_s?)}", "amount": #{amount}}))
    end
  end

  struct RefundCard < JoobQPro::Workflows::ActivityJob
    @queue = "workflow-activities"
    def perform_step(state : Hash(String, JSON::Any)) : JSON::Any
      JSON::Any.new("refunded-#{state["order_id"]?.try(&.as_s?) || "ord-1"}")
    end
  end

  struct PackItems < JoobQPro::Workflows::ActivityJob
    @queue = "workflow-activities"
    def perform_step(state : Hash(String, JSON::Any)) : JSON::Any
      if state["fail_at"]?.try(&.as_s?) == "pack_items"
        raise "Warehouse out of stock for #{state["order_id"]?.try(&.as_s?)}"
      end
      JSON::Any.new("packed")
    end
  end

  struct NotifyCustomer < JoobQPro::Workflows::ActivityJob
    @queue = "workflow-activities"
    def perform_step(state : Hash(String, JSON::Any)) : JSON::Any
      JSON::Any.new("notified #{state["order_id"]?.try(&.as_s?)}")
    end
  end
end
```
{% endcode %}
{% endstep %}

{% step %}
### Declare the Workflow Blueprint with `JoobQPro::Workflows::DSL`

In the same file, define the workflow blueprint that wires the steps, compensations, signal wait, durable timer, and searchable attributes together:

{% code title="src/workflows/order_fulfilment_workflow.cr (continued)" lineNumbers="true" %}
```crystal
module Acme::Fulfilment
  class OrderFulfilmentWorkflow
    include JoobQPro::Workflows::DSL

    workflow_name "order-fulfilment"
    version 1
    task_queue "workflows"
    timeout_ms 900_000_i64

    search_attributes do |state|
      attrs = {} of String => String | Int64 | Float64 | Bool
      if id = state["order_id"]?.try(&.as_s?)
        attrs["customer_id"] = id
      end
      if amt = state["amount"]?.try(&.as_i64?)
        attrs["order_total"] = amt
      end
      attrs
    end

    def blueprint : Nil
      step "reserve_inventory", ReserveInventory, retries: 2
      compensate "reserve_inventory", ReleaseInventory

      step "charge_card", ChargeCard, retries: 2
      compensate "charge_card", RefundCard

      wait_for_signal "manager_approval", signal: "approve"

      step "pack_items", PackItems, retries: 1
      sleep "cool_down", 2000_i64
      step "notify_customer", NotifyCustomer, retries: 2
    end
  end
end
```
{% endcode %}

{% hint style="info" %}
**Search Attributes**: Declaring `search_attributes` indexes custom business keys (`customer_id`, `order_total`) in Redis so your team can filter thousands of workflow runs in the JoobQUI Console or via `GET /api/v1/workflows?attr.customer_id=ord-42`!
{% endhint %}
{% endstep %}

{% step %}
### Start a Workflow Run from Your Application (or Console)

You can trigger `order-fulfilment` from your application code using `engine.start` or via the JoobQUI REST API / Console:

{% tabs %}
{% tab title="💎 From Your Crystal App" %}
```crystal
run_id = workflow_engine.start(
  name: "order-fulfilment",
  input: JSON.parse(%({"order_id": "ord-42", "amount": 250})),
  version: 1
)
```
{% endtab %}

{% tab title="🌐 Via JoobQUI REST API" %}
```bash
curl -X POST "https://your-joobqui-host/api/v1/workflows" \
  -H "Authorization: Bearer $JOOBQUI_API_TOKEN" \
  -H "Content-Type: application/json" \
  -d '{
    "name": "order-fulfilment",
    "version": 1,
    "input": { "order_id": "ord-42", "amount": 250 }
  }'
```
{% endtab %}
{% endtabs %}

Open **Workflows** (`/ui/workflows`) in the JoobQUI Console and click the new run:
- `reserve_inventory` and `charge_card` are **Completed** ✅.
- The workflow is paused at `manager_approval` waiting for the `"approve"` signal — consuming **zero worker threads** while waiting!
{% endstep %}

{% step %}
### Deliver an External Signal to Resume the Workflow

When a manager approves the order in your admin app (or directly in the JoobQUI Console), send the `"approve"` signal:

{% tabs %}
{% tab title="🖥️ In the JoobQUI Console" %}
1. On the workflow run detail page, click **Send signal**.
2. Set **Signal name** to `approve` and **Payload** to `{"approved_by": "alex@acme.io"}`.
3. Click **Send** and watch the DAG advance through `pack_items`, `cool_down`, and `notify_customer` to **Completed**!
{% endtab %}

{% tab title="🌐 From Your Webhook / Backend API" %}
```bash
curl -X POST "https://your-joobqui-host/api/v1/workflows/$RUN_ID/signal" \
  -H "Authorization: Bearer $JOOBQUI_API_TOKEN" \
  -H "Content-Type: application/json" \
  -d '{
    "signal": "approve",
    "payload": { "approved_by": "alex@acme.io" }
  }'
```
{% endtab %}
{% endtabs %}
{% endstep %}

{% step %}
### Watch Automatic Saga Compensation Roll Back a Failed Order

What happens if `pack_items` fails **after** the customer's card has already been charged? Start a workflow with `"fail_at": "pack_items"`:

```json
{
  "order_id": "ord-99",
  "amount": 500,
  "fail_at": "pack_items"
}
```

Send the `"approve"` signal and watch the **Event History Timeline** in JoobQUI:

```mermaid
flowchart LR
    subgraph Forward["1. Forward Execution"]
        R1["reserve_inventory ✅"] --> C1["charge_card ✅"]
        C1 --> A1["manager_approval ✅"]
        A1 --> P1["pack_items ❌ · Out of stock!"]
    end

    subgraph Saga["2. Automatic Reverse Saga Compensation"]
        P1 -.->|"Unwind in reverse"| C2["RefundCard 🔄 · Undoes charge_card"]
        C2 --> R2["ReleaseInventory 🔄 · Undoes reserve_inventory"]
    end
```

1. `pack_items` fails after exhausting its retry.
2. The workflow transitions to `Compensating` and runs `RefundCard` **first**, followed by `ReleaseInventory` (**reverse order** of completion!).
3. Every compensation event (`CompensationScheduled`, `CompensationCompleted`) is permanently recorded in the run's history timeline.
{% endstep %}
{% endstepper %}

---

## 🎉 What's Next?

Next, let's automate recurring schedules for your jobs and workflows and set up production alerting:

➡️ **[Tutorial 3: Automate Schedules & Production Alerting](03-schedules-and-alerts.md)**
