---
description: >-
  Author an event-sourced order fulfillment workflow in your Crystal application
  with steps, human approval signals, durable timers, and automatic Saga rollback.
icon: diagram-project
---

# 2. Build a Durable Workflow & Saga in Your App

A single background job is great for isolated tasks like sending an email. But what happens when a business process spans **multiple services, human approvals, durable timers, and financial side effects** that must be rolled back if a downstream step fails?

With **JoobQ Pro** and **JoobQUI**, you write durable workflows in plain Crystal using `JoobQPro::Workflows::DSL`, and start and signal them from any of the 9 languages. Every step's result is recorded in an append-only event log in Redis so your workflow can pause for days waiting on an external signal, survive worker restarts without re-running completed activities, and automatically execute **Saga compensations** in reverse order when a step fails.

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

Create `src/workflows/order_fulfilment_workflow.cr` in your application. Each step runs an activity, a class whose `perform(input, ctx)` does one piece of work, and steps with external side effects (reserving inventory, charging a card) pair with a compensation activity that undoes the work if a later step fails. In the other SDKs an activity is a function that takes the step's input and the execution context:

{% tabs %}
{% tab title="💎 Crystal" %}
{% code title="src/workflows/order_fulfilment_workflow.cr" lineNumbers="true" %}
```crystal
require "joobq_pro"

module Acme::Fulfilment
  extend JoobQPro::Workflows::DSL

  struct Order
    include JSON::Serializable

    getter order_id : String
    getter amount : Int32 = 100
    # "pack_items" makes packing fail for good, so the saga compensates
    getter fail_at : String? = nil
  end

  class ReserveInventory
    def perform(input : Order, ctx : JoobQPro::Workflows::ActivityContext) : JSON::Any
      JSON.parse({reservation: "res-#{input.order_id}"}.to_json)
    end
  end

  class ReleaseInventory
    def perform(input : Order, ctx : JoobQPro::Workflows::ActivityContext) : String
      "released res-#{input.order_id}"
    end
  end

  class ChargeCard
    def perform(input : Order, ctx : JoobQPro::Workflows::ActivityContext) : JSON::Any
      JSON.parse({charge: "ch-#{input.order_id}", amount: input.amount}.to_json)
    end
  end

  class RefundCard
    def perform(input : Order, ctx : JoobQPro::Workflows::ActivityContext) : String
      "refunded ch-#{input.order_id}"
    end
  end

  class PackItems
    def perform(input : Order, ctx : JoobQPro::Workflows::ActivityContext) : String
      if input.fail_at == "pack_items"
        raise JoobQPro::Workflows::NonRetryableError.new("Warehouse out of stock for #{input.order_id}")
      end
      "packed"
    end
  end

  class NotifyCustomer
    def perform(input : Order, ctx : JoobQPro::Workflows::ActivityContext) : String
      "notified #{input.order_id}"
    end
  end

  {% for activity in %w[ReserveInventory ReleaseInventory ChargeCard RefundCard PackItems NotifyCustomer] %}
    JoobQPro::Workflows.register_activity Acme::Fulfilment::{{ activity.id }}
  {% end %}
end
```
{% endcode %}
{% endtab %}

{% tab title="🐍 Python" %}
{% code title="workflows/fulfilment_activities.py" lineNumbers="true" %}
```python
from joobq import ExecutionContext, NonRetryableError


def reserve_inventory(inp, ctx: ExecutionContext):
    return {"reservation": f"res-{inp['order_id']}"}


def release_inventory(reserved, ctx: ExecutionContext):
    return f"released {reserved['reservation']}"


def charge_card(inp, ctx: ExecutionContext):
    return {"charge": f"ch-{inp['order_id']}", "amount": inp["amount"]}


def refund_card(charged, ctx: ExecutionContext):
    return f"refunded {charged['charge']}"


def pack_items(inp, ctx: ExecutionContext):
    if inp.get("fail_at") == "pack_items":
        raise NonRetryableError(f"Warehouse out of stock for {inp['order_id']}")
    return "packed"


def notify_customer(inp, ctx: ExecutionContext):
    return f"notified {inp['order_id']}"
```
{% endcode %}
{% endtab %}

{% tab title="🟦 TypeScript" %}
{% code title="src/workflows/fulfilmentActivities.ts" lineNumbers="true" %}
```typescript
import { NonRetryableError, type ExecutionContext } from '../../vendor/joobq-sdk/typescript/index.ts'

export interface Order {
  order_id: string
  amount: number
  fail_at?: string | null
}

type Ctx = ExecutionContext

export const reserveInventory = (inp: Order, _ctx: Ctx) => ({ reservation: `res-${inp.order_id}` })
export const releaseInventory = (reserved: { reservation: string }, _ctx: Ctx) => `released ${reserved.reservation}`
export const chargeCard = (inp: Order, _ctx: Ctx) => ({ charge: `ch-${inp.order_id}`, amount: inp.amount })
export const refundCard = (charged: { charge: string }, _ctx: Ctx) => `refunded ${charged.charge}`

export function packItems(inp: Order, _ctx: Ctx): string {
  if (inp.fail_at === 'pack_items') {
    throw new NonRetryableError(`Warehouse out of stock for ${inp.order_id}`)
  }
  return 'packed'
}

export const notifyCustomer = (inp: Order, _ctx: Ctx) => `notified ${inp.order_id}`
```
{% endcode %}
{% endtab %}

{% tab title="💎 Ruby" %}
{% code title="app/workflows/fulfilment_activities.rb" lineNumbers="true" %}
```ruby
require_relative "../../vendor/joobq-sdk/ruby/lib/joobq"

module Fulfilment
  RESERVE_INVENTORY = ->(inp, _ctx) { { "reservation" => "res-#{inp["order_id"]}" } }
  RELEASE_INVENTORY = ->(reserved, _ctx) { "released #{reserved["reservation"]}" }
  CHARGE_CARD = ->(inp, _ctx) { { "charge" => "ch-#{inp["order_id"]}", "amount" => inp["amount"] } }
  REFUND_CARD = ->(charged, _ctx) { "refunded #{charged["charge"]}" }

  PACK_ITEMS = lambda do |inp, _ctx|
    raise JoobQ::NonRetryableError, "Warehouse out of stock for #{inp["order_id"]}" if inp["fail_at"] == "pack_items"

    "packed"
  end

  NOTIFY_CUSTOMER = ->(inp, _ctx) { "notified #{inp["order_id"]}" }
end
```
{% endcode %}
{% endtab %}

{% tab title="🐹 Go" %}
{% code title="fulfilment_activities.go" lineNumbers="true" %}
```go
package main

import (
	"fmt"

	joobq "github.com/azutoolkit/joobq-sdk-go"
)

// App holds what your activities need (database pools, payment clients, ...).
type App struct{}

type Ctx = *joobq.ExecutionContext[*App]

func ReserveInventory(in map[string]any, _ Ctx) (any, error) {
	return map[string]any{"reservation": fmt.Sprintf("res-%v", in["order_id"])}, nil
}

func ReleaseInventory(reserved map[string]any, _ Ctx) (any, error) {
	return fmt.Sprintf("released %v", reserved["reservation"]), nil
}

func ChargeCard(in map[string]any, _ Ctx) (any, error) {
	return map[string]any{"charge": fmt.Sprintf("ch-%v", in["order_id"]), "amount": in["amount"]}, nil
}

func RefundCard(charged map[string]any, _ Ctx) (any, error) {
	return fmt.Sprintf("refunded %v", charged["charge"]), nil
}

func PackItems(in map[string]any, _ Ctx) (any, error) {
	if in["fail_at"] == "pack_items" {
		return nil, joobq.NewNonRetryableError(fmt.Sprintf("warehouse out of stock for %v", in["order_id"]))
	}
	return "packed", nil
}

func NotifyCustomer(in map[string]any, _ Ctx) (any, error) {
	return fmt.Sprintf("notified %v", in["order_id"]), nil
}
```
{% endcode %}
{% endtab %}

{% tab title="🦀 Rust" %}
{% code title="src/fulfilment_activities.rs" lineNumbers="true" %}
```rust
use joobq::ExecutionContext;

/// What your activities need (database pools, payment clients, ...).
pub struct App;

// Handlers get JSON text in and return JSON text: parse it with the JSON crate you use.
pub fn reserve_inventory(_order: &str, _ctx: &mut ExecutionContext<App>) -> Result<String, String> {
    Ok(r#"{"reservation":"res-ord-42"}"#.to_string())
}

pub fn release_inventory(reserved: &str, _ctx: &mut ExecutionContext<App>) -> Result<String, String> {
    Ok(format!(r#"{{"released":{reserved}}}"#))
}

pub fn charge_card(_order: &str, _ctx: &mut ExecutionContext<App>) -> Result<String, String> {
    Ok(r#"{"charge":"ch-ord-42","amount":250}"#.to_string())
}

pub fn refund_card(charged: &str, _ctx: &mut ExecutionContext<App>) -> Result<String, String> {
    Ok(format!(r#"{{"refunded":{charged}}}"#))
}

pub fn pack_items(order: &str, _ctx: &mut ExecutionContext<App>) -> Result<String, String> {
    if order.contains(r#""fail_at":"pack_items""#) {
        return Err("Warehouse out of stock".to_string());
    }
    Ok(r#""packed""#.to_string())
}

pub fn notify_customer(_order: &str, _ctx: &mut ExecutionContext<App>) -> Result<String, String> {
    Ok(r#""notified""#.to_string())
}
```
{% endcode %}
{% endtab %}

{% tab title="☕ Java" %}
{% code title="src/main/java/com/acme/FulfilmentActivities.java" lineNumbers="true" %}
```java
package com.acme;

import io.joobq.JoobQClient.ExecutionContext;
import io.joobq.JoobQClient.NonRetryableException;

/** Handlers get JSON text in and return JSON text: parse it with the JSON library you use. */
public final class FulfilmentActivities {
    /** What your activities need (database pools, payment clients, ...). */
    public record App() {}

    public static String reserveInventory(String order, ExecutionContext<App> ctx) {
        return "{\"reservation\":\"res-ord-42\"}";
    }

    public static String releaseInventory(String reserved, ExecutionContext<App> ctx) {
        return "{\"released\":" + reserved + "}";
    }

    public static String chargeCard(String order, ExecutionContext<App> ctx) {
        return "{\"charge\":\"ch-ord-42\",\"amount\":250}";
    }

    public static String refundCard(String charged, ExecutionContext<App> ctx) {
        return "{\"refunded\":" + charged + "}";
    }

    public static String packItems(String order, ExecutionContext<App> ctx) {
        if (order.contains("\"fail_at\":\"pack_items\"")) {
            throw new NonRetryableException("Warehouse out of stock");
        }
        return "\"packed\"";
    }

    public static String notifyCustomer(String order, ExecutionContext<App> ctx) {
        return "\"notified\"";
    }

    private FulfilmentActivities() {}
}
```
{% endcode %}
{% endtab %}

{% tab title="🐘 PHP" %}
{% code title="src/Workflows/FulfilmentActivities.php" lineNumbers="true" %}
```php
<?php

declare(strict_types=1);

namespace Acme\Workflows;

use JoobQ\ExecutionContext;
use JoobQ\NonRetryableException;

final class FulfilmentActivities
{
    public static function reserveInventory(array $inp, ExecutionContext $ctx): array
    {
        return ['reservation' => "res-{$inp['order_id']}"];
    }

    public static function releaseInventory(array $reserved, ExecutionContext $ctx): string
    {
        return "released {$reserved['reservation']}";
    }

    public static function chargeCard(array $inp, ExecutionContext $ctx): array
    {
        return ['charge' => "ch-{$inp['order_id']}", 'amount' => $inp['amount']];
    }

    public static function refundCard(array $charged, ExecutionContext $ctx): string
    {
        return "refunded {$charged['charge']}";
    }

    public static function packItems(array $inp, ExecutionContext $ctx): string
    {
        if (($inp['fail_at'] ?? null) === 'pack_items') {
            throw new NonRetryableException("Warehouse out of stock for {$inp['order_id']}");
        }
        return 'packed';
    }

    public static function notifyCustomer(array $inp, ExecutionContext $ctx): string
    {
        return "notified {$inp['order_id']}";
    }
}
```
{% endcode %}
{% endtab %}

{% tab title="🟣 .NET" %}
{% code title="Workflows/FulfilmentActivities.cs" lineNumbers="true" %}
```csharp
using System.Threading.Tasks;
using JoobQ;

/// <summary>What your activities need (database pools, payment clients, ...).</summary>
public sealed record App;

/// <summary>Handlers get the workflow input as JSON text: parse it with System.Text.Json.</summary>
public static class FulfilmentActivities
{
    public static Task<object?> ReserveInventory(string order, ExecutionContext<App> ctx) =>
        Task.FromResult<object?>(new { reservation = "res-ord-42" });

    public static Task<object?> ReleaseInventory(string order, ExecutionContext<App> ctx) =>
        Task.FromResult<object?>("released");

    public static Task<object?> ChargeCard(string order, ExecutionContext<App> ctx) =>
        Task.FromResult<object?>(new { charge = "ch-ord-42", amount = 250 });

    public static Task<object?> RefundCard(string order, ExecutionContext<App> ctx) =>
        Task.FromResult<object?>("refunded");

    public static Task<object?> PackItems(string order, ExecutionContext<App> ctx) =>
        order.Contains("\"fail_at\":\"pack_items\"")
            ? throw new NonRetryableException("Warehouse out of stock")
            : Task.FromResult<object?>("packed");

    public static Task<object?> NotifyCustomer(string order, ExecutionContext<App> ctx) =>
        Task.FromResult<object?>("notified");
}
```
{% endcode %}
{% endtab %}
{% endtabs %}
{% endstep %}

{% step %}
### Declare the Workflow Blueprint

In Crystal, the blueprint (`JoobQPro::Workflows::DSL`) wires the steps, compensations, signal wait and durable timer together, and a `JoobQPro::Workflows::Worker` registers it and runs the activities. The SDKs have the same builder (`workflow`, `step`, `compensation`, `retry_policy`, `wait_for`, `timer`); you register the blueprint on the worker from tutorial 1:

{% tabs %}
{% tab title="💎 Crystal" %}
{% code title="src/workflows/order_fulfilment_workflow.cr (continued)" lineNumbers="true" %}
```crystal
module Acme::Fulfilment
  def self.order_fulfilment : JoobQPro::Workflows::Blueprint
    workflow "order-fulfilment" do
      order = {order_id: input(:order_id), amount: input(:amount), fail_at: input(:fail_at)}

      step "reserve_inventory", ReserveInventory, input: order, compensate: compensation(ReleaseInventory)
      step "charge_card", ChargeCard, input: order,
        retry: retry_policy(attempts: 3, initial: 1500.milliseconds), compensate: compensation(RefundCard)

      wait_for "manager_approval", signal: "approve", timeout: 10.minutes

      step "pack_items", PackItems, input: order
      timer "cool_down", for: 2.seconds
      step "notify_customer", NotifyCustomer, input: order
    end
  end
end

# In your worker process:
worker = JoobQPro::Workflows::Worker.new.register(Acme::Fulfilment.order_fulfilment).start
```
{% endcode %}
{% endtab %}

{% tab title="🐍 Python" %}
{% code title="workflows/order_fulfilment.py" lineNumbers="true" %}
```python
from joobq import compensation, input, retry_policy, workflow

from workflows.fulfilment_activities import (
    charge_card, notify_customer, pack_items, refund_card, release_inventory, reserve_inventory,
)

order = {"order_id": input("order_id"), "amount": input("amount"), "fail_at": input("fail_at")}

OrderFulfilment = (
    workflow("sdk-order-fulfilment", task_queue="fulfilment-python")
    .step("reserve_inventory", reserve_inventory, input=order, compensate=compensation(release_inventory))
    .step("charge_card", charge_card, input=order,
          retry=retry_policy(attempts=3, initial_ms=1500), compensate=compensation(refund_card))
    .wait_for("manager_approval", signal="approve")
    .step("pack_items", pack_items, input=order)
    .timer("cool_down", for_ms=2_000)
    .step("notify_customer", notify_customer, input=order)
)

# In worker.py: worker.register_workflow(OrderFulfilment)
```
{% endcode %}

{% hint style="info" %}
An SDK workflow runs as one task in your worker, start to finish: `wait_for` and `timer` record a checkpoint and do not pause the run, and retries happen inside the worker. For a run that waits for the `approve` signal, start the Crystal-defined `order-fulfilment` workflow from Python (next step): the JoobQUI engine runs it.
{% endhint %}
{% endtab %}

{% tab title="🟦 TypeScript" %}
{% code title="src/workflows/orderFulfilment.ts" lineNumbers="true" %}
```typescript
import { compensation, input, retryPolicy, workflow } from '../../vendor/joobq-sdk/typescript/index.ts'
import {
  chargeCard, notifyCustomer, packItems, refundCard, releaseInventory, reserveInventory,
} from './fulfilmentActivities.ts'

const order = { order_id: input('order_id'), amount: input('amount'), fail_at: input('fail_at') }

export const OrderFulfilment = workflow('sdk-order-fulfilment', { taskQueue: 'fulfilment-typescript' })
  .step('reserve_inventory', reserveInventory, { input: order, compensate: compensation(releaseInventory) })
  .step('charge_card', chargeCard, {
    input: order,
    retry: retryPolicy({ attempts: 3, initialMs: 1500 }),
    compensate: compensation(refundCard),
  })
  .waitFor('manager_approval', { signal: 'approve' })
  .step('pack_items', packItems, { input: order })
  .timer('cool_down', { forMs: 2_000 })
  .step('notify_customer', notifyCustomer, { input: order })

// In src/worker.ts: worker.registerWorkflow(OrderFulfilment)
```
{% endcode %}

{% hint style="info" %}
An SDK workflow runs as one task in your worker, start to finish: `waitFor` and `timer` record a checkpoint and do not pause the run, and retries happen inside the worker. For a run that waits for the `approve` signal, start the Crystal-defined `order-fulfilment` workflow from TypeScript (next step): the JoobQUI engine runs it.
{% endhint %}
{% endtab %}

{% tab title="💎 Ruby" %}
{% code title="app/workflows/order_fulfilment.rb" lineNumbers="true" %}
```ruby
require_relative "fulfilment_activities"

OrderFulfilment = JoobQ.workflow("sdk-order-fulfilment", task_queue: "fulfilment-ruby") do
  order = { "order_id" => input(:order_id), "amount" => input(:amount), "fail_at" => input(:fail_at) }

  step :reserve_inventory, Fulfilment::RESERVE_INVENTORY, input: order,
       compensate: compensation(Fulfilment::RELEASE_INVENTORY)
  step :charge_card, Fulfilment::CHARGE_CARD, input: order,
       retry: retry_policy(attempts: 3, initial_ms: 1500), compensate: compensation(Fulfilment::REFUND_CARD)
  wait_for :manager_approval, signal: "approve"
  step :pack_items, Fulfilment::PACK_ITEMS, input: order
  timer :cool_down, for_ms: 2_000
  step :notify_customer, Fulfilment::NOTIFY_CUSTOMER, input: order
end

# In worker.rb: worker.register_workflow(OrderFulfilment)
```
{% endcode %}

{% hint style="info" %}
An SDK workflow runs as one task in your worker, start to finish: `wait_for` and `timer` record a checkpoint and do not pause the run, and retries happen inside the worker. For a run that waits for the `approve` signal, start the Crystal-defined `order-fulfilment` workflow from Ruby (next step): the JoobQUI engine runs it.
{% endhint %}
{% endtab %}

{% tab title="🐹 Go" %}
{% code title="order_fulfilment.go" lineNumbers="true" %}
```go
package main

import joobq "github.com/azutoolkit/joobq-sdk-go"

var order = map[string]any{
	"order_id": joobq.Input("order_id"),
	"amount":   joobq.Input("amount"),
	"fail_at":  joobq.Input("fail_at"),
}

var OrderFulfilment = joobq.Workflow[*App]("sdk-order-fulfilment", joobq.WorkflowOptions{TaskQueue: "fulfilment-go"}).
	Step("reserve_inventory", ReserveInventory,
		joobq.WithInput[*App](order),
		joobq.WithCompensate[*App](joobq.Compensation[*App](ReleaseInventory))).
	Step("charge_card", ChargeCard,
		joobq.WithInput[*App](order),
		joobq.WithRetry[*App](joobq.RetryPolicy(3, 1500, 2.0, 60_000)),
		joobq.WithCompensate[*App](joobq.Compensation[*App](RefundCard))).
	WaitFor("manager_approval", "approve", 600_000).
	Step("pack_items", PackItems, joobq.WithInput[*App](order)).
	Timer("cool_down", 2_000).
	Step("notify_customer", NotifyCustomer, joobq.WithInput[*App](order))

// In main.go: worker.RegisterWorkflow(OrderFulfilment)
```
{% endcode %}

{% hint style="info" %}
An SDK workflow runs as one task in your worker, start to finish: `WaitFor` and `Timer` record a checkpoint and do not pause the run, and a step's retries run back to back inside the worker. For a run that waits for the `approve` signal, start the Crystal-defined `order-fulfilment` workflow from Go (next step): the JoobQUI engine runs it.
{% endhint %}
{% endtab %}

{% tab title="🦀 Rust" %}
{% code title="src/order_fulfilment.rs" lineNumbers="true" %}
```rust
use crate::fulfilment_activities::*;
use joobq::{retry_policy, Compensation, Workflow};

pub fn order_fulfilment() -> Workflow<App> {
    Workflow::new("sdk-order-fulfilment")
        .task_queue("fulfilment-rust")
        .step("reserve_inventory", reserve_inventory, None, Some(Compensation::new(release_inventory, None)))
        .step(
            "charge_card",
            charge_card,
            Some(retry_policy(3, 1500, 2.0, 60_000)),
            Some(Compensation::new(refund_card, None)),
        )
        .step("pack_items", pack_items, None, None)
        .step("notify_customer", notify_customer, None, None)
}
```
{% endcode %}

{% hint style="info" %}
The Rust `Workflow` has no `wait_for`, `timer` or step input references yet: every step gets the workflow input, a compensation gets its step's output, and every `Err` is retried (there is no non-retryable error). It runs in your process with `workflow.execute(input_json, &mut ctx)`. For a run that waits for the `approve` signal, start the Crystal-defined `order-fulfilment` workflow (next step).
{% endhint %}
{% endtab %}

{% tab title="☕ Java" %}
{% code title="src/main/java/com/acme/OrderFulfilment.java" lineNumbers="true" %}
```java
package com.acme;

import com.acme.FulfilmentActivities.App;
import io.joobq.JoobQClient.DSL;
import io.joobq.JoobQClient.WorkflowBlueprint;

public final class OrderFulfilment {
    public static final WorkflowBlueprint<App> WORKFLOW = DSL.<App>workflow("sdk-order-fulfilment")
        .taskQueue("fulfilment-java")
        .step("reserve_inventory", FulfilmentActivities::reserveInventory, null,
            DSL.compensation(FulfilmentActivities::releaseInventory, DSL.output("reserve_inventory")))
        .step("charge_card", FulfilmentActivities::chargeCard, DSL.retryPolicy(3, 1500, 2.0, 60_000),
            DSL.compensation(FulfilmentActivities::refundCard, DSL.output("charge_card")))
        .step("pack_items", FulfilmentActivities::packItems)
        .step("notify_customer", FulfilmentActivities::notifyCustomer);

    private OrderFulfilment() {}
}
```
{% endcode %}

{% hint style="info" %}
The Java `WorkflowBlueprint` has no `waitFor`, `timer` or step input references yet: every step gets the workflow input and a compensation gets its step's output. It runs in your process with `WORKFLOW.execute(inputJson, ctx)`. For a run that waits for the `approve` signal, start the Crystal-defined `order-fulfilment` workflow (next step).
{% endhint %}
{% endtab %}

{% tab title="🐘 PHP" %}
{% code title="src/Workflows/order_fulfilment.php" lineNumbers="true" %}
```php
<?php

declare(strict_types=1);

use Acme\Workflows\FulfilmentActivities as A;
use JoobQ\DSL;

$order = ['order_id' => DSL::input('order_id'), 'amount' => DSL::input('amount'), 'fail_at' => DSL::input('fail_at')];

$orderFulfilment = DSL::workflow('sdk-order-fulfilment', taskQueue: 'fulfilment-php')
    ->step('reserve_inventory', A::reserveInventory(...), input: $order,
        compensate: DSL::compensation(A::releaseInventory(...)))
    ->step('charge_card', A::chargeCard(...), input: $order,
        retry: DSL::retryPolicy(attempts: 3, initialMs: 1500), compensate: DSL::compensation(A::refundCard(...)))
    ->waitFor('manager_approval', signal: 'approve')
    ->step('pack_items', A::packItems(...), input: $order)
    ->timer('cool_down', forMs: 2000)
    ->step('notify_customer', A::notifyCustomer(...), input: $order);

// In worker.php: $worker->registerWorkflow($orderFulfilment);
```
{% endcode %}

{% hint style="info" %}
An SDK workflow runs as one task in your worker, start to finish: `waitFor` and `timer` record a checkpoint and do not pause the run, and a step's retries run back to back inside the worker. For a run that waits for the `approve` signal, start the Crystal-defined `order-fulfilment` workflow from PHP (next step): the JoobQUI engine runs it.
{% endhint %}
{% endtab %}

{% tab title="🟣 .NET" %}
{% code title="Workflows/OrderFulfilment.cs" lineNumbers="true" %}
```csharp
using JoobQ;

public static class OrderFulfilment
{
    public static readonly WorkflowBlueprint<App> Workflow =
        Dsl.Workflow<App>("sdk-order-fulfilment", taskQueue: "fulfilment-dotnet")
            .Step("reserve_inventory", FulfilmentActivities.ReserveInventory,
                compensate: Dsl.Compensation<App>(FulfilmentActivities.ReleaseInventory))
            .Step("charge_card", FulfilmentActivities.ChargeCard,
                retry: Dsl.RetryPolicy(attempts: 3, initialMs: 1500),
                compensate: Dsl.Compensation<App>(FulfilmentActivities.RefundCard))
            .Step("pack_items", FulfilmentActivities.PackItems)
            .Step("notify_customer", FulfilmentActivities.NotifyCustomer);
}
```
{% endcode %}

{% hint style="info" %}
The .NET `WorkflowBlueprint` has no `WaitFor`, `Timer` or step input references yet: every step and every compensation gets the workflow input. It runs in your process with `Workflow.ExecuteAsync(inputJson, ctx)`. For a run that waits for the `approve` signal, start the Crystal-defined `order-fulfilment` workflow (next step).
{% endhint %}
{% endtab %}
{% endtabs %}

{% hint style="info" %}
**Search Attributes**: Pass `search_attributes` when you start a run (for names declared in `JOOBQUI_WORKFLOW_ATTRIBUTES`, such as `customer_id:keyword,order_total:int`) so your team can filter thousands of workflow runs in the JoobQUI Console or via `GET /api/v1/workflows?attr.customer_id=ord-42`!
{% endhint %}
{% endstep %}

{% step %}
### Start a Workflow Run from Your Application (or Console)

Start `order-fulfilment` from your application code. From an SDK, a start by name goes through the gateway, and the JoobQUI engine runs the Crystal workflow; your SDK's own `sdk-order-fulfilment` starts the same way (`client.start(OrderFulfilment, input)` in Python, TypeScript and Ruby) and runs in your worker:

{% tabs %}
{% tab title="💎 Crystal" %}
```crystal
client = JoobQPro::Workflows::Client.new
run_id = client.start("order-fulfilment", {order_id: "ord-42", amount: 250})
```
{% endtab %}

{% tab title="🐍 Python" %}
```python
run = client.start_workflow("order-fulfilment", {"order_id": "ord-42", "amount": 250})
run_id = run["id"]
```
{% endtab %}

{% tab title="🟦 TypeScript" %}
```typescript
const run = await client.startWorkflow({ name: 'order-fulfilment', input: { order_id: 'ord-42', amount: 250 } })
const runId = run.id
```
{% endtab %}

{% tab title="💎 Ruby" %}
```ruby
run = client.start_workflow(name: "order-fulfilment", input: { "order_id" => "ord-42", "amount" => 250 })
run_id = run["id"]
```
{% endtab %}

{% tab title="🐹 Go" %}
```go
runID, err := client.StartWorkflow(ctx, joobq.StartWorkflowInput{
	Name:  "order-fulfilment",
	Input: map[string]any{"order_id": "ord-42", "amount": 250},
})
```
{% endtab %}

{% tab title="🦀 Rust" %}
```rust
// POST /api/v1/sdk/workflows with your HTTP client; the answer is {"id": ..., "created": ..., "status": ...}
let body = JoobQClient::start_workflow_body("order-fulfilment", r#"{"order_id":"ord-42","amount":250}"#, "{}", "workflows");
```
{% endtab %}

{% tab title="☕ Java" %}
```java
// The gateway's JSON answer: {"id": ..., "created": ..., "status": ...}
String run = client.startWorkflow("order-fulfilment", "{\"order_id\":\"ord-42\",\"amount\":250}", "workflows");
```
{% endtab %}

{% tab title="🐘 PHP" %}
```php
<?php
$run = $client->startWorkflow('order-fulfilment', ['order_id' => 'ord-42', 'amount' => 250]);
$runId = $run['id'];
```
{% endtab %}

{% tab title="🟣 .NET" %}
```csharp
// The gateway's JSON answer: {"id": ..., "created": ..., "status": ...}
var run = await client.StartWorkflowAsync("order-fulfilment", new { order_id = "ord-42", amount = 250 });
```
{% endtab %}
{% endtabs %}

Or with the JoobQUI REST API:

```bash
curl -X POST "https://your-joobqui-host/api/v1/workflows" \
  -H "Authorization: Bearer $JOOBQUI_API_TOKEN" \
  -H "Content-Type: application/json" \
  -d '{
    "name": "order-fulfilment",
    "input": { "order_id": "ord-42", "amount": 250 }
  }'
```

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
    "name": "approve",
    "payload": { "approved_by": "alex@acme.io" }
  }'
```
{% endtab %}
{% endtabs %}

Or from your application code:

{% tabs %}
{% tab title="💎 Crystal" %}
```crystal
client.signal(run_id, "approve", JSON.parse(%({"approved_by": "alex@acme.io"})))
```
{% endtab %}

{% tab title="🐍 Python" %}
```python
client.signal_workflow(run_id, "approve", {"approved_by": "alex@acme.io"})
```
{% endtab %}

{% tab title="🟦 TypeScript" %}
```typescript
await client.signalWorkflow(runId, 'approve', { approved_by: 'alex@acme.io' })
```
{% endtab %}

{% tab title="💎 Ruby" %}
```ruby
client.signal_workflow(id: run_id, name: "approve", payload: { "approved_by" => "alex@acme.io" })
```
{% endtab %}

{% tab title="🐹 Go" %}
```go
err := client.SignalWorkflow(ctx, runID, "approve", map[string]any{"approved_by": "alex@acme.io"})
```
{% endtab %}

{% tab title="🦀 Rust" %}
{% hint style="info" %}
The Rust SDK has no signal call yet. Send `POST /api/v1/sdk/workflows/<run id>/signal` with the body `{"name": "approve", "payload": {"approved_by": "alex@acme.io"}}` and the SDK token as the Bearer token, with your HTTP client.
{% endhint %}
{% endtab %}

{% tab title="☕ Java" %}
```java
client.signalWorkflow(runId, "approve", "{\"approved_by\":\"alex@acme.io\"}");
```
{% endtab %}

{% tab title="🐘 PHP" %}
```php
<?php
$client->signalWorkflow($runId, 'approve', ['approved_by' => 'alex@acme.io']);
```
{% endtab %}

{% tab title="🟣 .NET" %}
```csharp
await client.SignalWorkflowAsync(runId, "approve", new { approved_by = "alex@acme.io" });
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

1. `pack_items` fails with a non-retryable error, so it is not retried.
2. The workflow transitions to `Compensating` and runs `RefundCard` **first**, followed by `ReleaseInventory` (**reverse order** of completion!).
3. Every compensation event (`CompensationStarted`, and `CompensationFailed` if an undo fails) is permanently recorded in the run's history timeline.
{% endstep %}
{% endstepper %}

---

## 🎉 What's Next?

Next, let's automate recurring schedules for your jobs and workflows and set up production alerting:

➡️ **[Tutorial 3: Automate Schedules & Production Alerting](03-schedules-and-alerts.md)**
