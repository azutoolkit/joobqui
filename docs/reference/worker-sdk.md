---
description: >-
  Unified multi-language worker SDKs for JoobQ background queues and JoobQ Pro
  durable workflows across Crystal, Python, TypeScript, Ruby, Go, Rust, Java,
  PHP, and .NET.
icon: code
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

# Polyglot Worker SDKs & Unified DSL Reference

The **JoobQUI Unified Worker SDK** provides native background queue consumers, scheduled job handlers, and durable event-sourced workflow runners across all 9 supported enterprise languages: **Crystal**, **Python**, **TypeScript** (Node.js), **Ruby**, **Go**, **Rust**, **Java**, **PHP**, and **.NET** (C#). Every SDK connects to the JoobQUI Gateway (`/api/v1/sdk`) or directly to Redis, sharing identical execution semantics, retry policies, and cryptographic payload protection.

Whether defining an individual asynchronous job or orchestrating a distributed saga with compensation activities, all 9 SDKs implement the Canonical Cross-Language Naming Matrix: declaring destination `queue` names, retry limits (`retries`), end-to-end payload encryption (`encrypted_fields` / sealed properties), non-retryable error handling (`NonRetryableError` / `NonRetryableException`), and execution callbacks via `perform(payload, ctx)`.

---

## 0. Installation & Prerequisites

Each JoobQUI Worker SDK is distributed through standard language package registries or generated directly from your gateway via `./bin/joobqui-selfhosted sdk:generate`. Install the client package in your application:

- **Crystal**: Add `azutoolkit/joobq` and `azutoolkit/joobq_pro` to your `shard.yml`.
- **Python**: Install `joobq` via `pip install joobq`. Requires Python 3.10+.
- **TypeScript / Node.js**: Install `@joobq/sdk` via `npm install @joobq/sdk` or `pnpm add @joobq/sdk`.
- **Ruby**: Add `gem "joobq"` to your `Gemfile` or install via `bundle add joobq`.
- **Go**: Fetch the module via `go get github.com/azutoolkit/joobq`.
- **Rust**: Add `joobq_sdk` via `cargo add joobq_sdk` or edit your `Cargo.toml`.
- **Java**: Add `io.joobq:joobq-sdk` to your Maven `pom.xml` or Gradle build.
- **PHP**: Require `azutoolkit/joobq` via `composer require azutoolkit/joobq`.
- **.NET (C#)**: Add `JoobQ` via `dotnet add package JoobQ`.

---

## 1. Job Definition & Sealed Fields

A JoobQ background job represents a unit of asynchronous work executed by worker processes. Every job definition declares:
- **`queue`**: The destination queue name (e.g. `billing-crystal`, `billing-python`, `billing-typescript`, `billing-ruby`, `billing-go`, `billing-rust`, `billing-java`, `billing-php`, `billing-dotnet`).
- **`retries`**: The maximum number of retry attempts before moving failing jobs to the Dead-Letter Queue (DLQ).
- **`encrypted_fields` (Sealed Properties)**: Sensitive payload keys (such as `card_last4`, PII, or access tokens) encrypted end-to-end with AES-256-GCM in worker memory before publishing to Redis or JoobQUI.
- **`perform(payload, ctx)`**: The execution handler receiving the decrypted job payload and runtime execution context.

The following tabbed examples illustrate job definition with encrypted fields across all 9 languages:

{% tabs %}
{% tab title="💎 Crystal" %}
{% code title="src/jobs/fraud_risk_job.cr" lineNumbers="true" %}
```crystal
struct FraudRiskAssessmentJob
  include JoobQ::Job
  @queue = "billing-crystal"
  @retries = 3
  encrypted_property card_last4 : String = "", job_name: "FraudRiskAssessmentJob"

  property order_id : String = ""
  property amount_cents : Int32 = 0

  def perform
    Log.info { "Risk assessed for order #{@order_id}" }
  end
end
```
{% endcode %}
{% endtab %}

{% tab title="🐍 Python" %}
{% code title="jobs/fraud_risk_job.py" lineNumbers="true" %}
```python
from joobq import Job

class FraudRiskAssessmentJob(Job):
    queue = "billing-python"
    retries = 3
    encrypted_fields = ["card_last4"]

    @staticmethod
    def perform(payload, ctx):
        return ctx.app.score_transaction(payload, ctx.context.get("tenant_id"))
```
{% endcode %}
{% endtab %}

{% tab title="🟦 TypeScript" %}
{% code title="src/jobs/fraudRiskJob.ts" lineNumbers="true" %}
```typescript
import { defineJob } from '@joobq/sdk'

export const FraudRiskAssessmentJob = defineJob({
  name: 'FraudRiskAssessmentJob',
  queue: 'billing-typescript',
  retries: 3,
  encryptedFields: ['card_last4'],
  async perform(payload, ctx) {
    return await ctx.app.scoreTransaction(payload, ctx.context.tenantId)
  },
})
```
{% endcode %}
{% endtab %}

{% tab title="💎 Ruby" %}
{% code title="app/jobs/fraud_risk_job.rb" lineNumbers="true" %}
```ruby
require "joobq"

class FraudRiskAssessmentJob
  include JoobQ::Job
  queue "billing-ruby"
  retries 3
  encrypted_fields "card_last4"

  def self.perform(payload, ctx)
    ctx.app.score_transaction(payload, ctx.context["tenant_id"])
  end
end
```
{% endcode %}
{% endtab %}

{% tab title="🐹 Go" %}
{% code title="jobs/fraud_risk_job.go" lineNumbers="true" %}
```go
var FraudRiskAssessmentJob = joobq.DefineJob[*App]("FraudRiskAssessmentJob", joobq.JobOptions{
	Queue:           "billing-go",
	Retries:         3,
	EncryptedFields: []string{"card_last4"},
}, func(payload map[string]any, ctx *joobq.ExecutionContext[*App]) (any, error) {
	return ctx.App.ScoreTransaction(payload, ctx.Context["tenant_id"])
})
```
{% endcode %}
{% endtab %}

{% tab title="🦀 Rust" %}
{% code title="src/jobs/fraud_risk_job.rs" lineNumbers="true" %}
```rust
use joobq_sdk::JobDef;
use serde_json::Value;

pub fn build_fraud_job() -> JobDef<App> {
    JobDef::new("FraudRiskAssessmentJob", "billing-rust", |payload, ctx| {
        let val: Value = serde_json::from_str(payload).unwrap_or(Value::Null);
        ctx.app.score_transaction(&val, ctx.context.get("tenant_id"))
    })
    .retries(3)
    .encrypted_fields(vec!["card_last4".to_string()])
}
```
{% endcode %}
{% endtab %}

{% tab title="☕ Java" %}
{% code title="src/main/java/io/joobq/example/FraudRiskJob.java" lineNumbers="true" %}
```java
public static final JobDefinition<AppContext> FRAUD_JOB = new JobDefinition<>(
    "FraudRiskAssessmentJob",
    "billing-java",
    3,
    List.of("card_last4"),
    (payloadJson, ctx) -> ctx.getApp().scoreTransaction(payloadJson, ctx.getContext().get("tenant_id"))
);
```
{% endcode %}
{% endtab %}

{% tab title="🐘 PHP" %}
{% code title="src/Jobs/FraudRiskAssessmentJob.php" lineNumbers="true" %}
```php
<?php
final class FraudRiskAssessmentJob extends Job
{
    public static string $queue = 'billing-php';
    public static int $retries = 3;
    public static array $encryptedFields = ['card_last4'];

    public static function perform(array $payload, ExecutionContext $ctx): mixed
    {
        return $ctx->app->scoreTransaction($payload, $ctx->context['tenant_id'] ?? null);
    }
}
```
{% endcode %}
{% endtab %}

{% tab title="🟣 .NET" %}
{% code title="Jobs/FraudRiskAssessmentJob.cs" lineNumbers="true" %}
```csharp
public static readonly JobDefinition<AppContext> FraudRiskAssessmentJob = new(
    name: "FraudRiskAssessmentJob",
    queue: "billing-dotnet",
    retries: 3,
    encryptedFields: new[] { "card_last4" },
    perform: async (payloadJson, ctx) =>
        await ctx.App.ScoreTransactionAsync(payloadJson, ctx.Context.GetValueOrDefault("tenant_id"))
);
```
{% endcode %}
{% endtab %}
{% endtabs %}

---

## 2. Non-Retryable Error Handling

By default, any unhandled exception raised during `perform` triggers exponential backoff retries up to the configured `retries` count. However, fatal errors such as invalid card numbers, expired credentials, or corrupted schemas cannot succeed on retry.

To short-circuit the retry loop immediately and route the failed job directly to the Dead-Letter Queue (DLQ) without wasting worker compute, throw or raise `NonRetryableError` (in Crystal, Python, TypeScript, Ruby, Go, and Rust) or `NonRetryableException` (in Java, PHP, and .NET). This marks the job as terminally failed and records the failure in the audit log.

{% tabs %}
{% tab title="💎 Crystal" %}
{% code title="NonRetryableError in Crystal" lineNumbers="true" %}
```crystal
def perform
  if @card_last4 == "0000"
    raise JoobQPro::Workflows::NonRetryableError.new("Card expired or flagged as stolen")
  end
  Log.info { "Risk assessed for order #{@order_id}" }
end
```
{% endcode %}
{% endtab %}

{% tab title="🐍 Python" %}
{% code title="NonRetryableError in Python" lineNumbers="true" %}
```python
from joobq import NonRetryableError

@staticmethod
def perform(payload, ctx):
    if payload.get("card_last4") == "0000":
        raise NonRetryableError("Card expired or flagged as stolen")
    return ctx.app.score_transaction(payload, ctx.context.get("tenant_id"))
```
{% endcode %}
{% endtab %}

{% tab title="🟦 TypeScript" %}
{% code title="NonRetryableError in TypeScript" lineNumbers="true" %}
```typescript
import { NonRetryableError } from '@joobq/sdk'

async perform(payload, ctx) {
  if (payload.card_last4 === '0000') {
    throw new NonRetryableError('Card expired or flagged as stolen')
  }
  return await ctx.app.scoreTransaction(payload, ctx.context.tenantId)
}
```
{% endcode %}
{% endtab %}

{% tab title="💎 Ruby" %}
{% code title="NonRetryableError in Ruby" lineNumbers="true" %}
```ruby
def self.perform(payload, ctx)
  if payload["card_last4"] == "0000"
    raise JoobQ::NonRetryableError, "Card expired or flagged as stolen"
  end
  ctx.app.score_transaction(payload, ctx.context["tenant_id"])
end
```
{% endcode %}
{% endtab %}

{% tab title="🐹 Go" %}
{% code title="NonRetryableError in Go" lineNumbers="true" %}
```go
if payload["card_last4"] == "0000" {
	return nil, joobq.NewNonRetryableError("card expired or flagged as stolen")
}
return ctx.App.ScoreTransaction(payload, ctx.Context["tenant_id"])
```
{% endcode %}
{% endtab %}

{% tab title="🦀 Rust" %}
{% code title="NonRetryableError in Rust" lineNumbers="true" %}
```rust
if val.get("card_last4").and_then(|v| v.as_str()) == Some("0000") {
    return Err(NonRetryableError::new("Card expired or flagged as stolen").message);
}
ctx.app.score_transaction(&val, ctx.context.get("tenant_id"))
```
{% endcode %}
{% endtab %}

{% tab title="☕ Java" %}
{% code title="NonRetryableException in Java" lineNumbers="true" %}
```java
if (payloadJson != null && payloadJson.contains("\"card_last4\":\"0000\"")) {
    throw new NonRetryableException("Card expired or flagged as stolen");
}
return ctx.getApp().scoreTransaction(payloadJson, ctx.getContext().get("tenant_id"));
```
{% endcode %}
{% endtab %}

{% tab title="🐘 PHP" %}
{% code title="NonRetryableException in PHP" lineNumbers="true" %}
```php
<?php
if (($payload['card_last4'] ?? '') === '0000') {
    throw new NonRetryableException('Card expired or flagged as stolen');
}
return $ctx->app->scoreTransaction($payload, $ctx->context['tenant_id'] ?? null);
```
{% endcode %}
{% endtab %}

{% tab title="🟣 .NET" %}
{% code title="NonRetryableException in .NET" lineNumbers="true" %}
```csharp
if (payloadJson.Contains("\"card_last4\":\"0000\""))
{
    throw new NonRetryableException("Card expired or flagged as stolen");
}
return await ctx.App.ScoreTransactionAsync(payloadJson, ctx.Context.GetValueOrDefault("tenant_id"));
```
{% endcode %}
{% endtab %}
{% endtabs %}

---

## 3. Workflow Builder & Saga Compensations

JoobQ Pro durable workflows orchestrate complex multi-step distributed processes with event-sourced persistence and automatic Saga compensations. Using `workflow` and `step`, you define activity steps, retry policies (`retry_policy`), and inverse rollback actions (`compensation`).

If any step in the workflow fails terminally (such as encountering `NonRetryableError`), JoobQUI executes compensation handlers in **Last-In-First-Out (LIFO)** order to unwind previously completed activities (e.g., executing `refund_payment` first and `release_inventory` second if `dispatch_shipment` fails), guaranteeing eventual consistency across microservices in Crystal, Python, TypeScript, Ruby, Go, Rust, Java, PHP, and .NET.

{% tabs %}
{% tab title="💎 Crystal" %}
{% code title="src/workflows/order_checkout_workflow.cr" lineNumbers="true" %}
```crystal
OrderCheckoutWorkflow = workflow "OrderCheckoutWorkflow", version: 1, timeout: 15.minutes do
  step :reserve_inventory, ReserveInventoryActivity,
    input: {
      order_id: input(:order_id),
      sku: input(:sku),
      customer_id: ref("input.customer.id")
    },
    retry: retry_policy(attempts: 3, initial: 500.milliseconds, backoff: 2.0),
    compensate: compensation(ReleaseInventoryActivity, input: output(:reserve_inventory))

  wait_for :manager_approval, signal: "approve", timeout: 10.minutes

  step :capture_payment, CapturePaymentActivity,
    input: {
      order_id: input(:order_id),
      reservation_id: ref("steps.reserve_inventory.output.reservation_id")
    },
    compensate: compensation(RefundPaymentActivity, input: output(:capture_payment))

  timer :cool_down, for: 2.seconds
  step :dispatch_shipment, DispatchShipmentActivity, input: output(:capture_payment)
end
```
{% endcode %}
{% endtab %}

{% tab title="🐍 Python" %}
{% code title="workflows/order_checkout.py" lineNumbers="true" %}
```python
from joobq import workflow, retry_policy, compensation, input, output, ref

OrderCheckoutWorkflow = (
    workflow("OrderCheckoutWorkflow", version=1, timeout_ms=900_000)
    .step(
        "reserve_inventory",
        lambda inp, ctx: ctx.app.reserve_stock(inp["sku"], 1),
        input={
            "order_id": input("order_id"),
            "sku": input("sku"),
            "customer_id": ref("input.customer.id"),
        },
        retry=retry_policy(attempts=3, initial_ms=500, backoff=2.0),
        compensate=compensation(
            lambda inp, ctx: ctx.app.release_stock(inp["reservation_id"]),
            input=output("reserve_inventory"),
        ),
    )
    .wait_for("manager_approval", signal="approve", timeout_ms=600_000)
    .step(
        "capture_payment",
        lambda inp, ctx: ctx.app.capture_payment(inp["order_id"]),
        input={
            "order_id": input("order_id"),
            "reservation_id": ref("steps.reserve_inventory.output.reservation_id"),
        },
        compensate=compensation(
            lambda inp, ctx: ctx.app.refund_payment(inp["charge_id"]),
            input=output("capture_payment"),
        ),
    )
    .timer("cool_down", for_ms=2_000)
    .step("dispatch_shipment", lambda inp, ctx: ctx.app.dispatch(inp), input=output("capture_payment"))
)
```
{% endcode %}
{% endtab %}

{% tab title="🟦 TypeScript" %}
{% code title="src/workflows/orderCheckout.ts" lineNumbers="true" %}
```typescript
import { workflow, retryPolicy, compensation, input, output, ref } from '@joobq/sdk'

export const OrderCheckoutWorkflow = workflow('OrderCheckoutWorkflow', { version: 1, timeoutMs: 900_000 })
  .step('reserve_inventory', async (inp, ctx) => ctx.app.reserveStock(inp.sku, 1), {
    input: {
      order_id: input('order_id'),
      sku: input('sku'),
      customer_id: ref('input.customer.id'),
    },
    retry: retryPolicy({ attempts: 3, initialMs: 500, backoff: 2.0 }),
    compensate: compensation(async (inp, ctx) => ctx.app.releaseStock(inp.reservation_id), {
      input: output('reserve_inventory'),
    }),
  })
  .waitFor('manager_approval', { signal: 'approve', timeoutMs: 600_000 })
  .step('capture_payment', async (inp, ctx) => ctx.app.capturePayment(inp.order_id), {
    input: {
      order_id: input('order_id'),
      reservation_id: ref('steps.reserve_inventory.output.reservation_id'),
    },
    compensate: compensation(async (inp, ctx) => ctx.app.refundPayment(inp.charge_id), {
      input: output('capture_payment'),
    }),
  })
  .timer('cool_down', { forMs: 2_000 })
  .step('dispatch_shipment', async (inp, ctx) => ctx.app.dispatch(inp), {
    input: output('capture_payment'),
  })
```
{% endcode %}
{% endtab %}

{% tab title="💎 Ruby" %}
{% code title="app/workflows/order_checkout_workflow.rb" lineNumbers="true" %}
```ruby
OrderCheckoutWorkflow = JoobQ.workflow("OrderCheckoutWorkflow", version: 1, timeout_ms: 900_000) do
  step :reserve_inventory,
       ->(inp, ctx) { ctx.app.reserve_stock(inp["sku"], 1) },
       input: {
         order_id: input(:order_id),
         sku: input(:sku),
         customer_id: ref("input.customer.id")
       },
       retry: retry_policy(attempts: 3, initial_ms: 500, backoff: 2.0),
       compensate: compensation(->(inp, ctx) { ctx.app.release_stock(inp["reservation_id"]) }, input: output(:reserve_inventory))

  wait_for :manager_approval, signal: "approve", timeout_ms: 600_000

  step :capture_payment,
       ->(inp, ctx) { ctx.app.capture_payment(inp["order_id"]) },
       input: {
         order_id: input(:order_id),
         reservation_id: ref("steps.reserve_inventory.output.reservation_id")
       },
       compensate: compensation(->(inp, ctx) { ctx.app.refund_payment(inp["charge_id"]) }, input: output(:capture_payment))

  timer :cool_down, for_ms: 2_000
  step :dispatch_shipment, ->(inp, ctx) { ctx.app.dispatch(inp) }, input: output(:capture_payment)
end
```
{% endcode %}
{% endtab %}

{% tab title="🐹 Go" %}
{% code title="workflows/order_checkout.go" lineNumbers="true" %}
```go
var OrderCheckoutWorkflow = joobq.Workflow[*App]("OrderCheckoutWorkflow", joobq.WorkflowOptions{
	Version:   1,
	TimeoutMs: 900_000,
	TaskQueue: "billing-go",
}).
	Step("reserve_inventory", func(inp map[string]any, ctx *joobq.ExecutionContext[*App]) (any, error) {
		return ctx.App.ReserveStock(fmt.Sprint(inp["sku"]), 1)
	},
		joobq.WithInput[*App](map[string]any{
			"order_id":    joobq.Input("order_id"),
			"sku":         joobq.Input("sku"),
			"customer_id": joobq.Ref("input.customer.id"),
		}),
		joobq.WithRetry[*App](joobq.RetryPolicy(3, 500, 2.0, 10000)),
		joobq.WithCompensate[*App](joobq.Compensation(func(inp map[string]any, ctx *joobq.ExecutionContext[*App]) (any, error) {
			return ctx.App.ReleaseStock(fmt.Sprint(inp["reservation_id"]))
		}, joobq.Output("reserve_inventory", "reservation_id"))),
	).
	WaitFor("manager_approval", "approve", 600_000).
	Step("capture_payment", func(inp map[string]any, ctx *joobq.ExecutionContext[*App]) (any, error) {
		return ctx.App.CapturePayment(fmt.Sprint(inp["order_id"]))
	},
		joobq.WithInput[*App](map[string]any{
			"order_id":       joobq.Input("order_id"),
			"reservation_id": joobq.Ref("steps.reserve_inventory.output.reservation_id"),
		}),
		joobq.WithCompensate[*App](joobq.Compensation(func(inp map[string]any, ctx *joobq.ExecutionContext[*App]) (any, error) {
			return ctx.App.RefundPayment(fmt.Sprint(inp["charge_id"]))
		}, joobq.Ref("steps.capture_payment.output.charge_id"))),
	).
	Timer("cool_down", 2000).
	Step("dispatch_shipment", func(inp map[string]any, ctx *joobq.ExecutionContext[*App]) (any, error) {
		return ctx.App.Dispatch(inp)
	}, joobq.WithInput[*App](joobq.Output("capture_payment")))
```
{% endcode %}
{% endtab %}

{% tab title="🦀 Rust" %}
{% code title="src/workflows/order_checkout.rs" lineNumbers="true" %}
```rust
pub fn build_checkout_workflow() -> Workflow<App> {
    Workflow::new("OrderCheckoutWorkflow")
        .version(1)
        .timeout_ms(900_000)
        .task_queue("billing-rust")
        .step(
            "reserve_inventory",
            |inp, ctx| {
                let data: Value = serde_json::from_str(inp).unwrap_or(Value::Null);
                let sku = data.get("sku").and_then(|v| v.as_str()).unwrap_or("SKU-PRO");
                ctx.app.reserve_stock(sku, 1)
            },
            Some(RetryPolicy::new(3, 500, 2.0, 10_000)),
            Some(Compensation::new(
                |inp, ctx| {
                    let data: Value = serde_json::from_str(inp).unwrap_or(Value::Null);
                    let res_id = data.get("reservation_id").and_then(|v| v.as_str()).unwrap_or("unknown");
                    ctx.app.release_stock(res_id)
                },
                Some(output("reserve_inventory", Some("reservation_id"))),
            )),
        )
        .step(
            "capture_payment",
            |inp, ctx| {
                let data: Value = serde_json::from_str(inp).unwrap_or(Value::Null);
                let order_id = data.get("order_id").and_then(|v| v.as_str()).unwrap_or("ord_unknown");
                ctx.app.capture_payment(order_id)
            },
            None,
            Some(Compensation::new(
                |inp, ctx| {
                    let data: Value = serde_json::from_str(inp).unwrap_or(Value::Null);
                    let charge_id = data.get("charge_id").and_then(|v| v.as_str()).unwrap_or("unknown");
                    ctx.app.refund_payment(charge_id)
                },
                Some(reference("steps.capture_payment.output.charge_id")),
            )),
        )
        .step("dispatch_shipment", |inp, ctx| {
            let data: Value = serde_json::from_str(inp).unwrap_or(Value::Null);
            ctx.app.dispatch(&data)
        }, None, None)
}
```
{% endcode %}
{% endtab %}

{% tab title="☕ Java" %}
{% code title="src/main/java/io/joobq/example/OrderCheckoutWorkflow.java" lineNumbers="true" %}
```java
public static final WorkflowBlueprint<AppContext> CHECKOUT_WF = DSL.<AppContext>workflow("OrderCheckoutWorkflow")
    .version(1)
    .timeoutMs(900_000L)
    .taskQueue("billing-java")
    .step(
        "reserve_inventory",
        (inp, ctx) -> ctx.getApp().reserveStock(extractJson(inp, "sku", "SKU-PRO"), 1),
        DSL.retryPolicy(3, 500, 2.0, 10_000),
        DSL.compensation(
            (inp, ctx) -> ctx.getApp().releaseStock(extractJson(inp, "reservation_id", "unknown")),
            DSL.output("reserve_inventory", "reservation_id")
        )
    )
    .step(
        "capture_payment",
        (inp, ctx) -> ctx.getApp().capturePayment(extractJson(inp, "order_id", "ord_101")),
        null,
        DSL.compensation(
            (inp, ctx) -> ctx.getApp().refundPayment(extractJson(inp, "charge_id", "unknown")),
            DSL.ref("steps.capture_payment.output.charge_id")
        )
    )
    .step("dispatch_shipment", (inp, ctx) -> ctx.getApp().dispatch(inp));
```
{% endcode %}
{% endtab %}

{% tab title="🐘 PHP" %}
{% code title="src/Workflows/OrderCheckoutWorkflow.php" lineNumbers="true" %}
```php
<?php
$checkoutWf = DSL::workflow('OrderCheckoutWorkflow', version: 1, timeoutMs: 900000, taskQueue: 'billing-php')
    ->step(
        name: 'reserve_inventory',
        handler: fn ($inp, $ctx) => $ctx->app->reserveStock((string)($inp['sku'] ?? 'SKU-PRO'), 1),
        input: [
            'order_id'    => DSL::input('order_id'),
            'sku'         => DSL::input('sku'),
            'customer_id' => DSL::ref('input.customer.id'),
        ],
        retry: DSL::retryPolicy(attempts: 3, initialMs: 500, backoff: 2.0, maximumMs: 10000),
        compensate: DSL::compensation(
            handler: fn ($inp, $ctx) => $ctx->app->releaseStock((string)($inp['reservation_id'] ?? 'unknown')),
            input: DSL::output('reserve_inventory', 'reservation_id')
        )
    )
    ->waitFor(name: 'manager_approval', signal: 'approve', timeoutMs: 600000)
    ->step(
        name: 'capture_payment',
        handler: fn ($inp, $ctx) => $ctx->app->capturePayment((string)($inp['order_id'] ?? 'ord_101')),
        input: [
            'order_id'       => DSL::input('order_id'),
            'reservation_id' => DSL::ref('steps.reserve_inventory.output.reservation_id'),
        ],
        compensate: DSL::compensation(
            handler: fn ($inp, $ctx) => $ctx->app->refundPayment((string)($inp['charge_id'] ?? 'unknown')),
            input: DSL::ref('steps.capture_payment.output.charge_id')
        )
    )
    ->timer(name: 'cool_down', forMs: 2000)
    ->step(name: 'dispatch_shipment', handler: fn ($inp, $ctx) => $ctx->app->dispatch($inp), input: DSL::output('capture_payment'));
```
{% endcode %}
{% endtab %}

{% tab title="🟣 .NET" %}
{% code title="Workflows/OrderCheckoutWorkflow.cs" lineNumbers="true" %}
```csharp
public static readonly WorkflowBlueprint<AppContext> OrderCheckoutWorkflow =
    Dsl.Workflow<AppContext>("OrderCheckoutWorkflow", version: 1, timeoutMs: 900000, taskQueue: "billing-dotnet")
        .Step(
            "reserve_inventory",
            (inp, ctx) => ctx.App.ReserveStockAsync(ExtractJson(inp, "sku", "SKU-PRO"), 1),
            retry: Dsl.RetryPolicy(attempts: 3, initialMs: 500, backoff: 2.0, maximumMs: 10000),
            compensate: Dsl.Compensation<AppContext>(
                (inp, ctx) => ctx.App.ReleaseStockAsync(ExtractJson(inp, "reservation_id", "unknown")),
                Dsl.Output("reserve_inventory", "reservation_id")
            )
        )
        .Step(
            "capture_payment",
            (inp, ctx) => ctx.App.CapturePaymentAsync(ExtractJson(inp, "order_id", "ord_101")),
            compensate: Dsl.Compensation<AppContext>(
                (inp, ctx) => ctx.App.RefundPaymentAsync(ExtractJson(inp, "charge_id", "unknown")),
                Dsl.Ref("steps.capture_payment.output.charge_id")
            )
        )
        .Step("dispatch_shipment", (inp, ctx) => ctx.App.DispatchAsync(inp));
```
{% endcode %}
{% endtab %}
{% endtabs %}

---

## 4. Dynamic Data References (`input`, `output`, `ref`)

Workflow steps pass parameters and dependencies dynamically without tight coupling:
- **`input(key)`**: References workflow initiation input payload parameters.
- **`output(step_name, key)`**: References the output result produced by a previously completed activity step.
- **`ref(path)` / `reference(path)`**: Resolves dynamic JSON pointers or nested property paths across step execution history.

Data references are evaluated at runtime by the decider engine, ensuring deterministic re-execution during crash recovery across Crystal, Python, TypeScript, Ruby, Go, Rust, Java, PHP, and .NET workers.

{% tabs %}
{% tab title="💎 Crystal" %}
{% code title="Crystal Data References" %}
```crystal
input: {
  order_id: input(:order_id),
  reservation_id: output(:reserve_inventory, :reservation_id),
  customer_id: ref("input.customer.id")
}
```
{% endcode %}
{% endtab %}

{% tab title="🐍 Python" %}
{% code title="Python Data References" %}
```python
from joobq import input, output, ref

step_input = {
    "order_id": input("order_id"),
    "reservation_id": output("reserve_inventory", "reservation_id"),
    "customer_id": ref("input.customer.id"),
}
```
{% endcode %}
{% endtab %}

{% tab title="🟦 TypeScript" %}
{% code title="TypeScript Data References" %}
```typescript
import { input, output, ref } from '@joobq/sdk'

const stepInput = {
  order_id: input('order_id'),
  reservation_id: output('reserve_inventory', 'reservation_id'),
  customer_id: ref('input.customer.id'),
}
```
{% endcode %}
{% endtab %}

{% tab title="💎 Ruby" %}
{% code title="Ruby Data References" %}
```ruby
input: {
  order_id: input(:order_id),
  reservation_id: output(:reserve_inventory, :reservation_id),
  customer_id: ref("input.customer.id")
}
```
{% endcode %}
{% endtab %}

{% tab title="🐹 Go" %}
{% code title="Go Data References" %}
```go
joobq.WithInput[*App](map[string]any{
	"order_id":       joobq.Input("order_id"),
	"reservation_id": joobq.Output("reserve_inventory", "reservation_id"),
	"customer_id":    joobq.Ref("input.customer.id"),
})
```
{% endcode %}
{% endtab %}

{% tab title="🦀 Rust" %}
{% code title="Rust Data References" %}
```rust
use joobq_sdk::{input, output, reference};

let order_id = input(Some("order_id"));
let reservation_id = output("reserve_inventory", Some("reservation_id"));
let customer_id = reference("input.customer.id");
```
{% endcode %}
{% endtab %}

{% tab title="☕ Java" %}
{% code title="Java Data References" %}
```java
String orderIdRef = DSL.input("order_id");
String reservationIdRef = DSL.output("reserve_inventory", "reservation_id");
String customerIdRef = DSL.ref("input.customer.id");
```
{% endcode %}
{% endtab %}

{% tab title="🐘 PHP" %}
{% code title="PHP Data References" %}
```php
<?php
$stepInput = [
    'order_id'       => DSL::input('order_id'),
    'reservation_id' => DSL::output('reserve_inventory', 'reservation_id'),
    'customer_id'    => DSL::ref('input.customer.id'),
];
```
{% endcode %}
{% endtab %}

{% tab title="🟣 .NET" %}
{% code title=".NET Data References" %}
```csharp
var orderIdRef = Dsl.Input("order_id");
var reservationIdRef = Dsl.Output("reserve_inventory", "reservation_id");
var customerIdRef = Dsl.Ref("input.customer.id");
```
{% endcode %}
{% endtab %}
{% endtabs %}

---

## 5. Flow Control Primitives (`wait_for`, `timer`, `parallel`, `sequence`)

Coordinate asynchronous operations and timing gates with durable flow control primitives:
- **`wait_for(name, signal:, timeout:)`**: Halts workflow execution until an external signal (e.g. `manager_approval`) is received via the JoobQUI API or Console, or until timeout.
- **`timer(name, for:)`**: Suspends workflow execution for a durable delay period without holding active worker threads or Redis connections.
- **`parallel` / `sequence`**: Orchestrates concurrent or sequential branch execution with fan-out and fan-in synchronization across all 9 languages.

{% tabs %}
{% tab title="💎 Crystal" %}
{% code title="Crystal Flow Control" %}
```crystal
wait_for :manager_approval, signal: "approve", timeout: 10.minutes
timer :cool_down, for: 2.seconds
parallel do
  step :notify_email, SendEmailActivity
  step :notify_slack, SendSlackActivity
end
```
{% endcode %}
{% endtab %}

{% tab title="🐍 Python" %}
{% code title="Python Flow Control" %}
```python
wf.wait_for("manager_approval", signal="approve", timeout_ms=600_000)
wf.timer("cool_down", for_ms=2_000)
wf.parallel(
    lambda b: b.step("notify_email", send_email).step("notify_slack", send_slack)
)
```
{% endcode %}
{% endtab %}

{% tab title="🟦 TypeScript" %}
{% code title="TypeScript Flow Control" %}
```typescript
wf.waitFor('manager_approval', { signal: 'approve', timeoutMs: 600_000 })
  .timer('cool_down', { forMs: 2_000 })
  .parallel((b) =>
    b.step('notify_email', sendEmail).step('notify_slack', sendSlack)
  )
```
{% endcode %}
{% endtab %}

{% tab title="💎 Ruby" %}
{% code title="Ruby Flow Control" %}
```ruby
wait_for :manager_approval, signal: "approve", timeout_ms: 600_000
timer :cool_down, for_ms: 2_000
parallel do
  step :notify_email, ->(inp, ctx) { ctx.app.send_email(inp) }
  step :notify_slack, ->(inp, ctx) { ctx.app.send_slack(inp) }
end
```
{% endcode %}
{% endtab %}

{% tab title="🐹 Go" %}
{% code title="Go Flow Control" %}
```go
wf.WaitFor("manager_approval", "approve", 600_000).
	Timer("cool_down", 2000).
	Parallel(func(b *joobq.WorkflowBlueprint[*App]) {
		b.Step("notify_email", sendEmail).Step("notify_slack", sendSlack)
	})
```
{% endcode %}
{% endtab %}

{% tab title="🦀 Rust" %}
{% code title="Rust Flow Control" %}
```rust
wf.step(
    "manager_approval",
    |_inp, ctx| ctx.step("manager_approval", || Ok("{\"approved\":true}".to_string())),
    None,
    None,
)
.step(
    "cool_down",
    |_inp, ctx| ctx.step("cool_down", || Ok("{\"waited_ms\":2000}".to_string())),
    None,
    None,
)
```
{% endcode %}
{% endtab %}

{% tab title="☕ Java" %}
{% code title="Java Flow Control" %}
```java
wf.step("manager_approval", (inp, ctx) -> ctx.step("manager_approval", () -> "{\"approved\":true}"))
  .step("cool_down", (inp, ctx) -> ctx.step("cool_down", () -> "{\"waited_ms\":2000}"));
```
{% endcode %}
{% endtab %}

{% tab title="🐘 PHP" %}
{% code title="PHP Flow Control" %}
```php
<?php
$wf->waitFor(name: 'manager_approval', signal: 'approve', timeoutMs: 600000)
   ->timer(name: 'cool_down', forMs: 2000)
   ->parallel(function ($b) {
       $b->step(name: 'notify_email', handler: fn ($inp, $ctx) => $ctx->app->sendEmail($inp))
         ->step(name: 'notify_slack', handler: fn ($inp, $ctx) => $ctx->app->sendSlack($inp));
   });
```
{% endcode %}
{% endtab %}

{% tab title="🟣 .NET" %}
{% code title=".NET Flow Control" %}
```csharp
wf.Step("manager_approval", (inp, ctx) => ctx.StepAsync("manager_approval", () => Task.FromResult<object?>("approved")))
  .Step("cool_down", (inp, ctx) => ctx.StepAsync("cool_down", () => Task.FromResult<object?>("waited_2000ms")));
```
{% endcode %}
{% endtab %}
{% endtabs %}

---

## 6. Worker Registration & Execution Startup

Worker processes host background job consumers and workflow deciders. After declaring jobs and workflows, register them with the worker runtime using `register_job` (or `registerJob` / `RegisterJob`) and `register_workflow` (or `registerWorkflow` / `RegisterWorkflow`), then start worker polling.

Workers automatically subscribe to declared queue channels, publish heartbeat health telemetry (including `team` and `service_name`) to `/api/v1/workers`, and ingest execution tasks from JoobQUI across Crystal, Python, TypeScript, Ruby, Go, Rust, Java, PHP, and .NET environments.

{% tabs %}
{% tab title="💎 Crystal" %}
{% code title="Crystal Worker Registration" lineNumbers="true" %}
```crystal
JoobQ::QueueFactory.register_job_type(FraudRiskAssessmentJob)
JoobQPro::Workflows::Worker.register(OrderCheckoutWorkflow)
JoobQ.start
```
{% endcode %}
{% endtab %}

{% tab title="🐍 Python" %}
{% code title="Python Worker Registration" lineNumbers="true" %}
```python
client = JoobQClient("http://127.0.0.1:8080", token="secret-token")
worker = JoobQWorker(
    client,
    "py-worker-1",
    team="payments-fintech",
    service_name="billing-service",
)
worker.register_job(FraudRiskAssessmentJob).register_workflow(OrderCheckoutWorkflow)
worker.start()
```
{% endcode %}
{% endtab %}

{% tab title="🟦 TypeScript" %}
{% code title="TypeScript Worker Registration" lineNumbers="true" %}
```typescript
const client = new JoobQClient({ baseUrl: 'http://127.0.0.1:8080', token: 'secret-token' })
const worker = new JoobQWorker(client, {
  team: 'commerce-checkout',
  serviceName: 'billing-service',
})
worker.registerJob(FraudRiskAssessmentJob).registerWorkflow(OrderCheckoutWorkflow)
worker.start()
```
{% endcode %}
{% endtab %}

{% tab title="💎 Ruby" %}
{% code title="Ruby Worker Registration" lineNumbers="true" %}
```ruby
client = JoobQ::Client.new(base_url: "http://127.0.0.1:8080", token: "secret-token")
worker = JoobQ::Worker.new(
  client,
  team: "commerce-checkout",
  service_name: "billing-service"
)
worker.register_job(FraudRiskAssessmentJob)
worker.register_workflow(OrderCheckoutWorkflow)
worker.start
```
{% endcode %}
{% endtab %}

{% tab title="🐹 Go" %}
{% code title="Go Worker Registration" lineNumbers="true" %}
```go
client := joobq.NewClient("http://127.0.0.1:8080", "secret-token")
app := &App{ServiceName: "billing-service"}
worker := joobq.NewWorker[*App](client, "billing-service", []string{"billing-go"}, app)
worker.RegisterJob(FraudRiskAssessmentJob).RegisterWorkflow(OrderCheckoutWorkflow)
```
{% endcode %}
{% endtab %}

{% tab title="🦀 Rust" %}
{% code title="Rust Worker Registration" lineNumbers="true" %}
```rust
let client = JoobQClient::new("http://127.0.0.1:8080", "secret-token");
let fraud_job = build_fraud_job();
let checkout_wf = build_checkout_workflow();
```
{% endcode %}
{% endtab %}

{% tab title="☕ Java" %}
{% code title="Java Worker Registration" lineNumbers="true" %}
```java
var client = new JoobQClient("http://127.0.0.1:8080", "secret-token");
client.registerWorker("billing-service", List.of(FRAUD_JOB.getQueue()), 4);
```
{% endcode %}
{% endtab %}

{% tab title="🐘 PHP" %}
{% code title="PHP Worker Registration" lineNumbers="true" %}
```php
<?php
$client = new JoobQClient('http://127.0.0.1:8080', 'secret-token');
$worker = new JoobQWorker($client, 'billing-service', ['billing-php'], new BillingApp());
$worker->registerJob(FraudRiskAssessmentJob::class)->registerWorkflow($checkoutWf);
```
{% endcode %}
{% endtab %}

{% tab title="🟣 .NET" %}
{% code title=".NET Worker Registration" lineNumbers="true" %}
```csharp
var client = new JoobQClient("http://127.0.0.1:8080", "secret-token");
await client.RegisterWorkerAsync("billing-service", new[] { FraudRiskAssessmentJob.Queue }, concurrency: 4);
```
{% endcode %}
{% endtab %}
{% endtabs %}
