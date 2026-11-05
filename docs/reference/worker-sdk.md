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

JoobQ workers run in 9 languages: **Crystal**, **Python**, **TypeScript** (Node.js), **Ruby**, **Go**, **Rust**, **Java**, **PHP**, and **.NET** (C#). Crystal workers use the JoobQ and JoobQ Pro shards and talk to your Redis directly. The other 8 SDKs (`sdks/<language>` in the joobqui repository) talk to the JoobQUI SDK gateway (`/api/v1/sdk`) with the SDK token: they enqueue jobs, start and signal workflows, poll tasks, heartbeat, and complete or fail tasks with a stack trace.

The SDKs share one vocabulary (a job's `queue` and `retries`, sealed fields, `NonRetryableError` / `NonRetryableException`, `workflow`, `step`, `compensation`, `retry_policy`, `input` / `output` / `ref`), but they are not equally complete yet. The table says what each one has today; the tabs below show the real API and say in a note where a language has a gap.

| | Crystal | Python | TypeScript | Ruby | Go | Rust | Java | PHP | .NET |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| Define and enqueue jobs | ✅ | ✅ | ✅ | ✅ | ✅ | body only | ✅ | ✅ | ✅ |
| Delayed enqueue | ✅ | ✅ | ✅ | ✅ | ✅ | — | — | ✅ | — |
| Sealed fields | ✅ in the worker | ✅ by the gateway | ✅ by the gateway | ✅ by the gateway | per enqueue | — | — | per enqueue | — |
| Worker run loop | ✅ | ✅ | ✅ | your loop | your loop | — | — | your loop | — |
| Start and signal workflows | ✅ | ✅ | ✅ | ✅ | ✅ | start body only | ✅ | ✅ | ✅ |
| Workflow steps, retries, compensation | ✅ durable | in the worker | in the worker | in the worker | in the worker | in the worker | in the worker | in the worker | in the worker |
| Step input references | ✅ | ✅ | ✅ | ✅ | ✅ | — | — | ✅ | — |
| `wait_for` / `timer` that pause the run | ✅ | checkpoint only | checkpoint only | checkpoint only | checkpoint only | — | — | checkpoint only | — |
| `parallel` / `sequence` | ✅ | ✅ | ✅ | ✅ | — | — | — | — | — |

*In the worker*: an SDK workflow runs as one task inside your worker, start to finish, and reports its step results to JoobQUI as checkpoints; JoobQUI's engine does not schedule its steps. *Your loop*: the SDK has a worker that dispatches a task to your handler, but no polling loop, so you poll and hand it tasks (tutorial 1 shows the loop). *Body only*: the Rust crate builds the gateway's request bodies and runs handlers in your process; you send the requests with your own HTTP client.

---

## 0. Installation & Prerequisites

- **Crystal**: add `azutoolkit/joobq` (and `azutoolkit/joobq-pro` for workflows) to your `shard.yml` and run `shards install`.
- **The other 8**: none is published to a package registry yet. Copy `sdks/<language>` from the joobqui repository into your project (or render it with `./bin/joobqui-selfhosted sdk:generate --lang <language>`) and reference it by path, as `examples/polyglot-demo/<language>` does. The examples on this page expect the copy in `vendor/joobq-sdk/<language>`; the website's SDK installation page shows the import for each language.

Every SDK worker needs the gateway's address and the SDK token. A self-hosted JoobQUI server serves the gateway once its own `JOOBQUI_SDK_TOKEN` is set (else it answers `503 sdk_token_not_configured`) and accepts that value as the Bearer token; the calls run with the operator role:

```bash
export JOOBQ_GATEWAY_URL=http://127.0.0.1:8080   # the JoobQUI server
export JOOBQUI_SDK_TOKEN=...                       # the server's JOOBQUI_SDK_TOKEN
```

---

## 1. Job Definition & Sealed Fields

A JoobQ background job represents a unit of asynchronous work executed by worker processes. Every job definition declares:
- **`queue`**: The destination queue name (e.g. `billing-crystal`, `billing-python`).
- **`retries`**: The maximum number of retry attempts before moving failing jobs to the Dead-Letter Queue (DLQ).
- **Sealed fields**: Sensitive payload keys (such as `card_last4`) encrypted with AES-256-GCM before they reach Redis. A Crystal worker seals them itself (`encrypted_property`); for the SDKs the gateway seals the fields the client lists in `encrypt_fields`, with the server's `JOOBQUI_PAYLOAD_KEYS` (see [Encrypt sensitive job fields](../how-to/seal-sensitive-job-payloads.md)).
- **`perform(payload, ctx)`**: The handler, which receives the (opened) payload and the execution context: `ctx.app` is the dependency container you gave the worker, `ctx.context` the request context (tenant, region, trace) propagated with the job.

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
from joobq import ExecutionContext, Job


class FraudRiskAssessmentJob(Job):
    queue = "billing-python"
    retries = 3
    encrypted_fields = ["card_last4"]

    @staticmethod
    def perform(payload, ctx: ExecutionContext):
        return ctx.app.score_transaction(payload, ctx.context.get("tenant_id"))
```
{% endcode %}
{% endtab %}

{% tab title="🟦 TypeScript" %}
{% code title="src/jobs/fraudRiskJob.ts" lineNumbers="true" %}
```typescript
import { defineJob } from '../../vendor/joobq-sdk/typescript/index.ts'

export interface BillingApp {
  scoreTransaction(payload: Record<string, unknown>, tenantId: unknown): Promise<{ risk_score: number }>
}

export const FraudRiskAssessmentJob = defineJob<BillingApp, Record<string, unknown>>({
  name: 'FraudRiskAssessmentJob',
  queue: 'billing-typescript',
  retries: 3,
  encryptedFields: ['card_last4'],
  async perform(payload, ctx) {
    return await ctx.app.scoreTransaction(payload, ctx.context.tenant_id)
  },
})
```
{% endcode %}
{% endtab %}

{% tab title="💎 Ruby" %}
{% code title="app/jobs/fraud_risk_job.rb" lineNumbers="true" %}
```ruby
require_relative "../../vendor/joobq-sdk/ruby/lib/joobq"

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
{% code title="fraud_risk_job.go" lineNumbers="true" %}
```go
package main

import joobq "github.com/azutoolkit/joobq-sdk-go"

// App is your dependency container.
type App struct{ Fraud interface{ Score(map[string]any, any) (any, error) } }

var FraudRiskAssessmentJob = joobq.DefineJob[*App]("FraudRiskAssessmentJob", joobq.JobOptions{
	Queue:           "billing-go",
	Retries:         3,
	EncryptedFields: []string{"card_last4"},
}, func(payload map[string]any, ec *joobq.ExecutionContext[*App]) (any, error) {
	return ec.App.Fraud.Score(payload, ec.Meta["tenant_id"])
})
```
{% endcode %}

{% hint style="info" %}
`Client.EnqueueJob` does not read the job definition: pass `EncryptFields: FraudRiskAssessmentJob.EncryptedFields` (with `Queue`, `JobType` and `MaxRetries`) in each `EnqueueJobInput`, or the field is not sealed.
{% endhint %}
{% endtab %}

{% tab title="🦀 Rust" %}
{% code title="src/fraud_risk_job.rs" lineNumbers="true" %}
```rust
use joobq::{ExecutionContext, JobDef};

pub struct App;

impl App {
    pub fn score_transaction(&self, payload: &str, tenant_id: Option<&String>) -> Result<String, String> {
        Ok(format!(r#"{{"tenant":{:?},"payload":{payload}}}"#, tenant_id))
    }
}

pub fn fraud_risk_job() -> JobDef<App> {
    JobDef::new("FraudRiskAssessmentJob", "billing-rust", |payload: &str, ctx: &mut ExecutionContext<App>| {
        ctx.app.score_transaction(payload, ctx.context.get("tenant_id"))
    })
    .retries(3)
    .encrypted_fields(vec!["card_last4".to_string()])
}
```
{% endcode %}

{% hint style="info" %}
`encrypted_fields` is stored on the `JobDef` but `enqueue_job_body` does not send it yet: add `"encrypt_fields": ["card_last4"]` to the body you post to `POST /api/v1/sdk/jobs`.
{% endhint %}
{% endtab %}

{% tab title="☕ Java" %}
{% code title="src/main/java/com/acme/FraudRiskJob.java" lineNumbers="true" %}
```java
package com.acme;

import io.joobq.JoobQClient.JobDefinition;
import java.util.List;

public final class FraudRiskJob {
    public interface App {
        String scoreTransaction(String payloadJson, String tenantId);
    }

    public static final JobDefinition<App> FRAUD_JOB = new JobDefinition<>(
        "FraudRiskAssessmentJob",
        "billing-java",
        3,
        List.of("card_last4"),
        (payloadJson, ctx) -> ctx.getApp().scoreTransaction(payloadJson, ctx.getContext().get("tenant_id")));

    private FraudRiskJob() {}
}
```
{% endcode %}

{% hint style="info" %}
`getEncryptedFields()` is stored but `enqueueJob` does not send it yet: post the job to `POST /api/v1/sdk/jobs` with `"encrypt_fields": ["card_last4"]` yourself.
{% endhint %}
{% endtab %}

{% tab title="🐘 PHP" %}
{% code title="src/Jobs/FraudRiskAssessmentJob.php" lineNumbers="true" %}
```php
<?php

declare(strict_types=1);

namespace Acme\Jobs;

use JoobQ\ExecutionContext;
use JoobQ\Job;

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

{% hint style="info" %}
`JoobQClient::enqueueJob` does not read the class: pass `['encrypt_fields' => FraudRiskAssessmentJob::$encryptedFields]` in its options, or the field is not sealed.
{% endhint %}
{% endtab %}

{% tab title="🟣 .NET" %}
{% code title="Jobs/FraudRiskAssessmentJob.cs" lineNumbers="true" %}
```csharp
using System.Collections.Generic;
using System.Threading.Tasks;
using JoobQ;

public sealed class AppContext
{
    public Task<object?> ScoreTransactionAsync(string payloadJson, object? tenantId) =>
        Task.FromResult<object?>(new { tenant_id = tenantId, risk_score = 0.1 });
}

public static class FraudJobs
{
    public static readonly JobDefinition<AppContext> FraudRiskAssessmentJob = new(
        name: "FraudRiskAssessmentJob",
        queue: "billing-dotnet",
        retries: 3,
        encryptedFields: new[] { "card_last4" },
        perform: (payloadJson, ctx) =>
            ctx.App.ScoreTransactionAsync(payloadJson, ctx.Context.GetValueOrDefault("tenant_id")));
}
```
{% endcode %}

{% hint style="info" %}
`EncryptedFields` is stored but `EnqueueJobAsync` does not send it yet: post the job to `POST /api/v1/sdk/jobs` with `"encrypt_fields": ["card_last4"]` yourself.
{% endhint %}
{% endtab %}
{% endtabs %}

---

## 2. Non-Retryable Error Handling

By default, any unhandled error raised during `perform` triggers retries up to the configured `retries` count. Fatal errors such as invalid card numbers or expired credentials cannot succeed on retry.

Raise `NonRetryableError` (Python, TypeScript, Ruby, Go) or `NonRetryableException` (Java, PHP, .NET) to stop retrying: the SDK reports the failure with `retryable: false`, and the gateway dead-letters the job at once. In Crystal, `JoobQPro::Workflows::NonRetryableError` stops a workflow activity's retry policy; a plain `JoobQ::Job` has no such error and retries up to its `@retries`.

{% tabs %}
{% tab title="💎 Crystal" %}
{% code title="src/workflows/screen_card_activity.cr" lineNumbers="true" %}
```crystal
class ScreenCardActivity
  def perform(input : JSON::Any, ctx : JoobQPro::Workflows::ActivityContext) : String
    if input["card_last4"]?.try(&.as_s?) == "0000"
      raise JoobQPro::Workflows::NonRetryableError.new("Card expired or flagged as stolen")
    end
    "screened"
  end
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
import { NonRetryableError, defineJob } from './vendor/joobq-sdk/typescript/index.ts'

defineJob<BillingApp, Record<string, unknown>>({
  name: 'FraudRiskAssessmentJob',
  queue: 'billing-typescript',
  async perform(payload, ctx) {
    if (payload.card_last4 === '0000') {
      throw new NonRetryableError('Card expired or flagged as stolen')
    }
    return await ctx.app.scoreTransaction(payload, ctx.context.tenant_id)
  },
})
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
return ec.App.Fraud.Score(payload, ec.Meta["tenant_id"])
```
{% endcode %}
{% endtab %}

{% tab title="🦀 Rust" %}
{% code title="NonRetryableError in Rust" lineNumbers="true" %}
```rust
// Your poll loop reports the failure; `retryable: false` dead-letters the job at once.
let body = JoobQClient::fail_task_body(
    &worker_id,
    "CardDeclined",
    "Card expired or flagged as stolen",
    false, // retryable
    "[]",
    "",
    "{}",
);
```
{% endcode %}

{% hint style="info" %}
`joobq::NonRetryableError` exists, but handlers return `Err(String)`, so the crate cannot tell a permanent failure from another: `Workflow::execute` retries every `Err`. Decide in your poll loop and send `fail_task_body` with `retryable` set to `false` to `POST /api/v1/sdk/tasks/<lease token>/fail`.
{% endhint %}
{% endtab %}

{% tab title="☕ Java" %}
{% code title="NonRetryableException in Java" lineNumbers="true" %}
```java
JobDefinition<App> job = JobDefinition.of("FraudRiskAssessmentJob", "billing-java", 3, (payloadJson, ctx) -> {
    if (payloadJson.contains("\"card_last4\":\"0000\"")) {
        throw new NonRetryableException("Card expired or flagged as stolen");
    }
    return ctx.getApp().scoreTransaction(payloadJson, ctx.getContext().get("tenant_id"));
});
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

JoobQ Pro durable workflows orchestrate multi-step processes with event-sourced persistence and automatic Saga compensations. Using `workflow` and `step`, you define activity steps, retry policies (`retry_policy`), and inverse rollback actions (`compensation`). If a step fails terminally, the compensations of the completed steps run in **Last-In-First-Out (LIFO)** order (e.g. `refund_payment` first and `release_inventory` second if `dispatch_shipment` fails).

In Crystal the JoobQUI engine runs the steps durably. The SDKs build the same shape, and run it inside the worker that receives the workflow task (see the table above).

{% tabs %}
{% tab title="💎 Crystal" %}
{% code title="src/workflows/order_checkout_workflow.cr" lineNumbers="true" %}
```crystal
OrderCheckoutWorkflow = workflow "OrderCheckoutWorkflow", version: 1, timeout: 15.minutes do
  step :reserve_inventory, ReserveInventoryActivity,
    input: {
      order_id:    input(:order_id),
      sku:         input(:sku),
      customer_id: ref("input.customer.id"),
    },
    retry: retry_policy(attempts: 3, initial: 500.milliseconds, backoff: 2.0),
    compensate: compensation(ReleaseInventoryActivity, input: output(:reserve_inventory))

  wait_for :manager_approval, signal: "approve", timeout: 10.minutes

  step :capture_payment, CapturePaymentActivity,
    input: {
      order_id:       input(:order_id),
      reservation_id: ref("steps.reserve_inventory.output.reservation_id"),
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
from joobq import compensation, input, output, ref, retry_policy, workflow

OrderCheckoutWorkflow = (
    workflow("OrderCheckoutWorkflow", version=1, timeout_ms=900_000, task_queue="billing-python")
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
import { compensation, input, output, ref, retryPolicy, workflow } from '../../vendor/joobq-sdk/typescript/index.ts'

export interface CheckoutApp {
  reserveStock(sku: string, qty: number): Promise<{ reservation_id: string }>
  releaseStock(reservationId: string): Promise<unknown>
  capturePayment(orderId: string): Promise<{ charge_id: string }>
  refundPayment(chargeId: string): Promise<unknown>
  dispatch(payment: unknown): Promise<unknown>
}

export const OrderCheckoutWorkflow = workflow<CheckoutApp>('OrderCheckoutWorkflow', {
  version: 1,
  timeoutMs: 900_000,
  taskQueue: 'billing-typescript',
})
  .step('reserve_inventory', async (inp, ctx) => ctx.app.reserveStock(inp.sku, 1), {
    input: { order_id: input('order_id'), sku: input('sku'), customer_id: ref('input.customer.id') },
    retry: retryPolicy({ attempts: 3, initialMs: 500, backoff: 2.0 }),
    compensate: compensation<CheckoutApp>(async (inp, ctx) => ctx.app.releaseStock(inp.reservation_id), {
      input: output('reserve_inventory'),
    }),
  })
  .waitFor('manager_approval', { signal: 'approve', timeoutMs: 600_000 })
  .step('capture_payment', async (inp, ctx) => ctx.app.capturePayment(inp.order_id), {
    input: { order_id: input('order_id'), reservation_id: ref('steps.reserve_inventory.output.reservation_id') },
    compensate: compensation<CheckoutApp>(async (inp, ctx) => ctx.app.refundPayment(inp.charge_id), {
      input: output('capture_payment'),
    }),
  })
  .timer('cool_down', { forMs: 2_000 })
  .step('dispatch_shipment', async (inp, ctx) => ctx.app.dispatch(inp), { input: output('capture_payment') })
```
{% endcode %}
{% endtab %}

{% tab title="💎 Ruby" %}
{% code title="app/workflows/order_checkout_workflow.rb" lineNumbers="true" %}
```ruby
OrderCheckoutWorkflow = JoobQ.workflow("OrderCheckoutWorkflow", version: 1, timeout_ms: 900_000, task_queue: "billing-ruby") do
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
{% code title="order_checkout.go" lineNumbers="true" %}
```go
package main

import (
	"fmt"

	joobq "github.com/azutoolkit/joobq-sdk-go"
)

// Checkout is your dependency container.
type Checkout interface {
	ReserveStock(sku string, qty int) (any, error)
	ReleaseStock(reservationID string) (any, error)
	CapturePayment(orderID string) (any, error)
	RefundPayment(chargeID string) (any, error)
	Dispatch(payment map[string]any) (any, error)
}

type Ctx = *joobq.ExecutionContext[Checkout]

var OrderCheckoutWorkflow = joobq.Workflow[Checkout]("OrderCheckoutWorkflow", joobq.WorkflowOptions{
	Version:   1,
	TimeoutMs: 900_000,
	TaskQueue: "billing-go",
}).
	Step("reserve_inventory", func(inp map[string]any, ec Ctx) (any, error) {
		return ec.App.ReserveStock(fmt.Sprint(inp["sku"]), 1)
	},
		joobq.WithInput[Checkout](map[string]any{
			"order_id":    joobq.Input("order_id"),
			"sku":         joobq.Input("sku"),
			"customer_id": joobq.Ref("input.customer.id"),
		}),
		joobq.WithRetry[Checkout](joobq.RetryPolicy(3, 500, 2.0, 10_000)),
		joobq.WithCompensate[Checkout](joobq.Compensation(func(inp map[string]any, ec Ctx) (any, error) {
			return ec.App.ReleaseStock(fmt.Sprint(inp["reservation_id"]))
		}, joobq.Output("reserve_inventory"))),
	).
	WaitFor("manager_approval", "approve", 600_000).
	Step("capture_payment", func(inp map[string]any, ec Ctx) (any, error) {
		return ec.App.CapturePayment(fmt.Sprint(inp["order_id"]))
	},
		joobq.WithInput[Checkout](map[string]any{
			"order_id":       joobq.Input("order_id"),
			"reservation_id": joobq.Ref("steps.reserve_inventory.output.reservation_id"),
		}),
		joobq.WithCompensate[Checkout](joobq.Compensation(func(inp map[string]any, ec Ctx) (any, error) {
			return ec.App.RefundPayment(fmt.Sprint(inp["charge_id"]))
		}, joobq.Output("capture_payment"))),
	).
	Timer("cool_down", 2_000).
	Step("dispatch_shipment", func(inp map[string]any, ec Ctx) (any, error) {
		return ec.App.Dispatch(inp)
	}, joobq.WithInput[Checkout](joobq.Output("capture_payment")))
```
{% endcode %}
{% endtab %}

{% tab title="🦀 Rust" %}
{% code title="src/order_checkout.rs" lineNumbers="true" %}
```rust
use joobq::{retry_policy, Compensation, ExecutionContext, Workflow};

pub struct App;

impl App {
    pub fn reserve_stock(&self, _order: &str) -> Result<String, String> { Ok(r#"{"reservation_id":"rsv_1"}"#.into()) }
    pub fn release_stock(&self, _reserved: &str) -> Result<String, String> { Ok(r#"{"released":true}"#.into()) }
    pub fn capture_payment(&self, _order: &str) -> Result<String, String> { Ok(r#"{"charge_id":"ch_1"}"#.into()) }
    pub fn refund_payment(&self, _charged: &str) -> Result<String, String> { Ok(r#"{"refunded":true}"#.into()) }
    pub fn dispatch(&self, _order: &str) -> Result<String, String> { Ok(r#"{"shipped":true}"#.into()) }
}

type Ctx<'a> = &'a mut ExecutionContext<App>;

pub fn order_checkout_workflow() -> Workflow<App> {
    Workflow::new("OrderCheckoutWorkflow")
        .version(1)
        .timeout_ms(900_000)
        .task_queue("billing-rust")
        .step(
            "reserve_inventory",
            |order: &str, ctx: Ctx| ctx.app.reserve_stock(order),
            Some(retry_policy(3, 500, 2.0, 10_000)),
            // A compensation gets its step's output (here: the reservation)
            Some(Compensation::new(|reserved: &str, ctx: Ctx| ctx.app.release_stock(reserved), None)),
        )
        .step(
            "capture_payment",
            |order: &str, ctx: Ctx| ctx.app.capture_payment(order),
            None,
            Some(Compensation::new(|charged: &str, ctx: Ctx| ctx.app.refund_payment(charged), None)),
        )
        .step("dispatch_shipment", |order: &str, ctx: Ctx| ctx.app.dispatch(order), None, None)
}
```
{% endcode %}

{% hint style="info" %}
The Rust `Workflow` has no `wait_for`, `timer` or step input references yet: every step gets the workflow input JSON, and a compensation gets its step's output (the `DataRef` argument of `Compensation::new` is not read).
{% endhint %}
{% endtab %}

{% tab title="☕ Java" %}
{% code title="src/main/java/com/acme/OrderCheckoutWorkflow.java" lineNumbers="true" %}
```java
package com.acme;

import io.joobq.JoobQClient.DSL;
import io.joobq.JoobQClient.WorkflowBlueprint;

public final class OrderCheckoutWorkflow {
    public interface App {
        String reserveStock(String orderJson);
        String releaseStock(String reservationJson);
        String capturePayment(String orderJson);
        String refundPayment(String chargeJson);
        String dispatch(String orderJson);
    }

    public static final WorkflowBlueprint<App> CHECKOUT_WF = DSL.<App>workflow("OrderCheckoutWorkflow")
        .version(1)
        .timeoutMs(900_000L)
        .taskQueue("billing-java")
        .step(
            "reserve_inventory",
            (order, ctx) -> ctx.getApp().reserveStock(order),
            DSL.retryPolicy(3, 500, 2.0, 10_000),
            // A compensation gets its step's output (here: the reservation)
            DSL.compensation((reserved, ctx) -> ctx.getApp().releaseStock(reserved), DSL.output("reserve_inventory")))
        .step(
            "capture_payment",
            (order, ctx) -> ctx.getApp().capturePayment(order),
            null,
            DSL.compensation((charged, ctx) -> ctx.getApp().refundPayment(charged), DSL.output("capture_payment")))
        .step("dispatch_shipment", (order, ctx) -> ctx.getApp().dispatch(order));

    private OrderCheckoutWorkflow() {}
}
```
{% endcode %}

{% hint style="info" %}
The Java `WorkflowBlueprint` has no `waitFor`, `timer` or step input references yet: every step gets the workflow input JSON, and a compensation gets its step's output (the `DataRef` argument of `DSL.compensation` is not read).
{% endhint %}
{% endtab %}

{% tab title="🐘 PHP" %}
{% code title="src/Workflows/OrderCheckoutWorkflow.php" lineNumbers="true" %}
```php
<?php

declare(strict_types=1);

use JoobQ\DSL;

$checkoutWf = DSL::workflow('OrderCheckoutWorkflow', version: 1, timeoutMs: 900000, taskQueue: 'billing-php')
    ->step(
        name: 'reserve_inventory',
        handler: fn ($inp, $ctx) => $ctx->app->reserveStock((string) ($inp['sku'] ?? ''), 1),
        input: [
            'order_id'    => DSL::input('order_id'),
            'sku'         => DSL::input('sku'),
            'customer_id' => DSL::ref('input.customer.id'),
        ],
        retry: DSL::retryPolicy(attempts: 3, initialMs: 500, backoff: 2.0, maximumMs: 10000),
        compensate: DSL::compensation(
            handler: fn ($inp, $ctx) => $ctx->app->releaseStock((string) ($inp['reservation_id'] ?? '')),
            input: DSL::output('reserve_inventory')
        )
    )
    ->waitFor(name: 'manager_approval', signal: 'approve', timeoutMs: 600000)
    ->step(
        name: 'capture_payment',
        handler: fn ($inp, $ctx) => $ctx->app->capturePayment((string) ($inp['order_id'] ?? '')),
        input: [
            'order_id'       => DSL::input('order_id'),
            'reservation_id' => DSL::ref('steps.reserve_inventory.output.reservation_id'),
        ],
        compensate: DSL::compensation(
            handler: fn ($inp, $ctx) => $ctx->app->refundPayment((string) ($inp['charge_id'] ?? '')),
            input: DSL::output('capture_payment')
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
using System.Threading.Tasks;
using JoobQ;

public interface ICheckoutApp
{
    Task<object?> ReserveStockAsync(string orderJson);
    Task<object?> ReleaseStockAsync(string orderJson);
    Task<object?> CapturePaymentAsync(string orderJson);
    Task<object?> RefundPaymentAsync(string orderJson);
    Task<object?> DispatchAsync(string orderJson);
}

public static class Checkout
{
    public static readonly WorkflowBlueprint<ICheckoutApp> OrderCheckoutWorkflow =
        Dsl.Workflow<ICheckoutApp>("OrderCheckoutWorkflow", version: 1, timeoutMs: 900000, taskQueue: "billing-dotnet")
            .Step(
                "reserve_inventory",
                (order, ctx) => ctx.App.ReserveStockAsync(order),
                retry: Dsl.RetryPolicy(attempts: 3, initialMs: 500, backoff: 2.0, maximumMs: 10000),
                compensate: Dsl.Compensation<ICheckoutApp>((order, ctx) => ctx.App.ReleaseStockAsync(order)))
            .Step(
                "capture_payment",
                (order, ctx) => ctx.App.CapturePaymentAsync(order),
                compensate: Dsl.Compensation<ICheckoutApp>((order, ctx) => ctx.App.RefundPaymentAsync(order)))
            .Step("dispatch_shipment", (order, ctx) => ctx.App.DispatchAsync(order));
}
```
{% endcode %}

{% hint style="info" %}
The .NET `WorkflowBlueprint` has no `WaitFor`, `Timer` or step input references yet: every step and every compensation gets the workflow input JSON (the `DataRef` argument of `Dsl.Compensation` is not read).
{% endhint %}
{% endtab %}
{% endtabs %}

---

## 4. Dynamic Data References (`input`, `output`, `ref`)

Workflow steps pass parameters and dependencies dynamically without tight coupling:
- **`input(key)`**: References workflow initiation input payload parameters.
- **`output(step_name, key)`**: References the output result produced by a previously completed activity step.
- **`ref(path)` / `reference(path)`**: Resolves a dotted path across the workflow input and step history (`input.customer.id`, `steps.reserve_inventory.output.reservation_id`).

In Crystal the engine evaluates them, which keeps re-execution deterministic during crash recovery. Python, TypeScript, Ruby, Go and PHP resolve them in the worker before calling the step. Rust, Java and .NET can build references but their steps do not take an input specification yet, so a reference changes nothing there.

{% tabs %}
{% tab title="💎 Crystal" %}
{% code title="Crystal Data References" %}
```crystal
step :create_shipment, CreateShipmentActivity, input: {
  order_id:       input(:order_id),
  reservation_id: output(:reserve_inventory, :reservation_id),
  customer_id:    ref("input.customer.id"),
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
import { input, output, ref } from './vendor/joobq-sdk/typescript/index.ts'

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
step :create_shipment, ->(inp, ctx) { ctx.app.create_shipment(inp) }, input: {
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
use joobq::{input, output, reference};

let order_id = input(Some("order_id"));
let reservation_id = output("reserve_inventory", Some("reservation_id"));
let customer_id = reference("input.customer.id");
```
{% endcode %}
{% endtab %}

{% tab title="☕ Java" %}
{% code title="Java Data References" %}
```java
DataRef orderIdRef = DSL.input("order_id");
DataRef reservationIdRef = DSL.output("reserve_inventory", "reservation_id");
DataRef customerIdRef = DSL.ref("input.customer.id");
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

Coordinate asynchronous operations and timing gates with flow control primitives:
- **`wait_for(name, signal:, timeout:)`**: In Crystal, halts the workflow until an external signal (e.g. `approve`) arrives through the JoobQUI API, an SDK's `signal_workflow` or the Console, or until the timeout.
- **`timer(name, for:)`**: In Crystal, suspends the workflow for a durable delay without holding a worker or a Redis connection.
- **`parallel` / `sequence`**: Group steps that run concurrently or in order.

{% hint style="warning" %}
In the SDKs, `wait_for` and `timer` do not pause the run yet: the in-worker executor records them as checkpoints and goes on (a timer of 50 ms or less sleeps). To wait for a signal from an SDK application, start a Crystal-defined workflow by name and send it the signal with `signal_workflow` (see [tutorial 2](../tutorials/02-your-first-durable-workflow.md)).
{% endhint %}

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
  .parallel((b) => {
    b.step('notify_email', sendEmail).step('notify_slack', sendSlack)
  })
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
	Timer("cool_down", 2_000).
	Step("notify_email", sendEmail).
	Step("notify_slack", sendSlack)
```
{% endcode %}

{% hint style="info" %}
The Go SDK has no `Parallel` or `Sequence` yet: steps run one after the other in the order they are declared.
{% endhint %}
{% endtab %}

{% tab title="🦀 Rust" %}
{% hint style="info" %}
The Rust `Workflow` has only `step`: no `wait_for`, `timer`, `parallel` or `sequence` yet. Steps run one after the other in the order they are declared.
{% endhint %}
{% endtab %}

{% tab title="☕ Java" %}
{% hint style="info" %}
The Java `WorkflowBlueprint` has only `step`: no `waitFor`, `timer`, `parallel` or `sequence` yet. Steps run one after the other in the order they are declared.
{% endhint %}
{% endtab %}

{% tab title="🐘 PHP" %}
{% code title="PHP Flow Control" %}
```php
<?php
$wf->waitFor(name: 'manager_approval', signal: 'approve', timeoutMs: 600000)
   ->timer(name: 'cool_down', forMs: 2000)
   ->step(name: 'notify_email', handler: fn ($inp, $ctx) => $ctx->app->sendEmail($inp))
   ->step(name: 'notify_slack', handler: fn ($inp, $ctx) => $ctx->app->sendSlack($inp));
```
{% endcode %}

{% hint style="info" %}
The PHP SDK has no `parallel` or `sequence` yet: steps run one after the other in the order they are declared.
{% endhint %}
{% endtab %}

{% tab title="🟣 .NET" %}
{% hint style="info" %}
The .NET `WorkflowBlueprint` has only `Step`: no `WaitFor`, `Timer`, `Parallel` or `Sequence` yet. Steps run one after the other in the order they are declared.
{% endhint %}
{% endtab %}
{% endtabs %}

---

## 6. Worker Registration & Execution Startup

Worker processes host background job consumers and workflow executors. After declaring jobs and workflows, register them with the worker (`register_job` / `registerJob` / `RegisterJob` and `register_workflow` / `registerWorkflow` / `RegisterWorkflow`), then start polling. A Crystal worker heartbeats into Redis; an SDK worker registers with the gateway (`POST /api/v1/sdk/workers/register`, with its `team` and `service_name` where the SDK sends them), which lists it on the **Workers** page.

{% tabs %}
{% tab title="💎 Crystal" %}
{% code title="Crystal Worker Registration" lineNumbers="true" %}
```crystal
JoobQ.configure do
  queue "billing-crystal", 4, FraudRiskAssessmentJob
end

workflows = JoobQPro::Workflows::Worker.new.register(OrderCheckoutWorkflow).start
JoobQ::WorkerRegistry.new.start
JoobQ.forge
```
{% endcode %}
{% endtab %}

{% tab title="🐍 Python" %}
{% code title="Python Worker Registration" lineNumbers="true" %}
```python
client = JoobQClient(os.environ["JOOBQ_GATEWAY_URL"], os.environ["JOOBQUI_SDK_TOKEN"])
worker = JoobQWorker(
    client,
    "py-worker-1",
    app_context=BillingApp(),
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
const client = new JoobQClient(process.env.JOOBQ_GATEWAY_URL!, process.env.JOOBQUI_SDK_TOKEN!)
const worker = new JoobQWorker<CheckoutApp>(client, {
  workerId: 'ts-worker-1',
  appContext: checkoutApp,
  team: 'commerce-checkout',
  serviceName: 'billing-service',
})
worker.registerJob(FraudRiskAssessmentJob).registerWorkflow(OrderCheckoutWorkflow)
await worker.start()
```
{% endcode %}
{% endtab %}

{% tab title="💎 Ruby" %}
{% code title="Ruby Worker Registration" lineNumbers="true" %}
```ruby
client = JoobQ::Client.new(gateway_url: ENV.fetch("JOOBQ_GATEWAY_URL"), token: ENV.fetch("JOOBQUI_SDK_TOKEN"))
worker = JoobQ::Worker.new(
  client: client,
  worker_id: "rb-worker-1",
  app_context: BillingApp.new,
  team: "commerce-checkout",
  service_name: "billing-service"
)
worker.register_job(FraudRiskAssessmentJob)
worker.register_workflow(OrderCheckoutWorkflow)

# No run loop in the Ruby SDK: register, then poll and hand tasks to the worker
client.register_worker(worker_id: "rb-worker-1", task_queues: worker.task_queues, team: "commerce-checkout", service_name: "billing-service")
loop do
  tasks = client.poll_tasks(worker_id: "rb-worker-1", task_queues: worker.task_queues, max_tasks: 4)
  tasks.empty? ? sleep(0.5) : tasks.each { |task| worker.process_task(task) }
end
```
{% endcode %}
{% endtab %}

{% tab title="🐹 Go" %}
{% code title="Go Worker Registration" lineNumbers="true" %}
```go
client := joobq.NewClient(os.Getenv("JOOBQ_GATEWAY_URL"), os.Getenv("JOOBQUI_SDK_TOKEN"))
client.ServiceName = "billing-service" // JOOBQ_SERVICE_NAME and JOOBQ_TEAM are read by default
worker := joobq.NewWorker[*App](client, "go-worker-1", []string{"billing-go"}, &App{})
worker.RegisterJob(FraudRiskAssessmentJob)

// No run loop in the Go SDK: register, then poll and hand tasks to the worker
_ = client.RegisterWorker(ctx, "go-worker-1", worker.TaskQueues, 4)
for {
	tasks, err := client.PollTasks(ctx, "go-worker-1", worker.TaskQueues, 4, 0)
	if err != nil || len(tasks) == 0 {
		time.Sleep(500 * time.Millisecond)
		continue
	}
	for _, task := range tasks {
		_ = worker.ProcessTask(ctx, task)
	}
}
```
{% endcode %}
{% endtab %}

{% tab title="🦀 Rust" %}
{% code title="Rust Worker Registration" lineNumbers="true" %}
```rust
let client = JoobQClient::new(env::var("JOOBQ_GATEWAY_URL")?, env::var("JOOBQUI_SDK_TOKEN")?);
let job = fraud_risk_job();
// POST this to client.endpoint("/api/v1/sdk/tasks/poll") with your HTTP client
let poll = JoobQClient::poll_tasks_body("rs-worker-1", &job.queue, 4, 5_000);
```
{% endcode %}

{% hint style="info" %}
The Rust SDK has no worker and no HTTP transport yet. Register with `POST /api/v1/sdk/workers/register` (`worker_id`, `sdk_language: "rust"`, `task_queues`), poll with the body above, run `(job.handler)(payload, &mut ctx)` or `workflow.execute(input, &mut ctx)`, and report with `complete_task_body` / `fail_task_body`.
{% endhint %}
{% endtab %}

{% tab title="☕ Java" %}
{% code title="Java Worker Registration" lineNumbers="true" %}
```java
var client = new JoobQClient(System.getenv("JOOBQ_GATEWAY_URL"), System.getenv("JOOBQUI_SDK_TOKEN"));
client.registerWorker("java-worker-1", List.of(FraudRiskJob.FRAUD_JOB.getQueue()), 4);
String polled = client.pollTasks("java-worker-1", List.of(FraudRiskJob.FRAUD_JOB.getQueue()), 4, 5_000);
```
{% endcode %}

{% hint style="info" %}
The Java SDK has no worker loop yet: `pollTasks` returns the gateway's raw JSON. Parse `tasks` with your JSON library, run the job's `getHandler()` (or `CHECKOUT_WF.execute(...)`) with an `ExecutionContext`, report with `completeTask` / `failTask`, and re-register at least every 30 seconds. `registerWorker` does not send `team` or `service_name`.
{% endhint %}
{% endtab %}

{% tab title="🐘 PHP" %}
{% code title="PHP Worker Registration" lineNumbers="true" %}
```php
<?php
$client = new JoobQClient((string) getenv('JOOBQ_GATEWAY_URL'), (string) getenv('JOOBQUI_SDK_TOKEN'));
$worker = new JoobQWorker($client, 'php-worker-1', ['billing-php'], new BillingApp());
$worker->registerJob(FraudRiskAssessmentJob::class)->registerWorkflow($checkoutWf);

// No run loop in the PHP SDK: register, then poll and hand tasks to the worker
$client->registerWorker('php-worker-1', ['billing-php'], 4, 'poll', null, 'billing-service', 'commerce-checkout');
while (true) {
    $tasks = $client->pollTasks('php-worker-1', ['billing-php'], 4);
    if ($tasks === []) {
        usleep(500_000);
        continue;
    }
    foreach ($tasks as $task) {
        $worker->processTask($task);
    }
}
```
{% endcode %}
{% endtab %}

{% tab title="🟣 .NET" %}
{% code title=".NET Worker Registration" lineNumbers="true" %}
```csharp
var client = new JoobQClient(
    Environment.GetEnvironmentVariable("JOOBQ_GATEWAY_URL")!,
    Environment.GetEnvironmentVariable("JOOBQUI_SDK_TOKEN")!);
await client.RegisterWorkerAsync("dotnet-worker-1", new[] { FraudJobs.FraudRiskAssessmentJob.Queue }, concurrency: 4);
var polled = await client.PollTasksAsync("dotnet-worker-1", new[] { FraudJobs.FraudRiskAssessmentJob.Queue }, maxTasks: 4);
```
{% endcode %}

{% hint style="info" %}
The .NET SDK has no worker loop yet: `PollTasksAsync` returns the gateway's raw JSON. Parse `tasks` with `System.Text.Json`, run the job's `Perform` (or `OrderCheckoutWorkflow.ExecuteAsync(...)`) with an `ExecutionContext<AppContext>`, report with `CompleteTaskAsync` / `FailTaskAsync`, and re-register at least every 30 seconds. `RegisterWorkerAsync` sends `JOOBQ_TEAM` but no `service_name`.
{% endhint %}
{% endtab %}
{% endtabs %}
