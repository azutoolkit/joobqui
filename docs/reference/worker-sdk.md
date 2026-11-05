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

The SDKs share one vocabulary (a job's `queue` and `retries`, sealed fields, `NonRetryableError` / `NonRetryableException`, `workflow`, `step`, `compensation`, `retry_policy`, `input` / `output` / `ref`) and one contract (`templates/sdks/CONTRACT.md`). `script/sdk-conformance` runs the same 13 scenarios through every language against a real server and checks the outcome through the console API.

| | Crystal | Python | TypeScript | Ruby | Go | Rust | Java | PHP | .NET |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| Define and enqueue jobs, delayed enqueue | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ |
| Sealed fields (from the job's definition) | ✅ in the worker | ✅ by the gateway | ✅ by the gateway | ✅ by the gateway | ✅ by the gateway | ✅ by the gateway | ✅ by the gateway | ✅ by the gateway | ✅ by the gateway |
| Worker run loop, lease renewal, graceful shutdown | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ one task at a time | ✅ |
| Workflow steps, retries, compensation | ✅ engine | in the worker | in the worker | in the worker | in the worker | in the worker | in the worker | in the worker | in the worker |
| Step input references | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ |
| Durable `wait_for` / `timer` | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ |
| `parallel` / `sequence` | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ in order | ✅ |
| Resume after a worker dies | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ |

*In the worker*: an SDK workflow runs as one task inside your worker and reports each finished node to JoobQUI as a checkpoint (with the lease heartbeat), so a worker that takes the run over resumes after the last one. *Durable*: at a `wait_for` or `timer` the worker hands the run back to the gateway and holds no lease; the gateway queues the task again when the signal arrives, the timer is due, or the wait times out (then the step fails with `SignalTimeout` and the run compensates). Crystal jobs have no non-retryable error yet: JoobQ retries every error until the job's retries run out.

---

## 0. Installation & Prerequisites

- **Crystal**: add `azutoolkit/joobq` (and `azutoolkit/joobq-pro` for workflows) to your `shard.yml` and run `shards install`.
- **The other 8** come from their package registries (from SDK version 0.1.0, tag `sdk-v0.1.0`):

| Language | Package | Install | Import |
| :--- | :--- | :--- | :--- |
| Python | `joobq-sdk` (PyPI) | `pip install joobq-sdk` | `from joobq import ...` |
| TypeScript | `@joobq/sdk` (npm) | `npm install @joobq/sdk` | `import { ... } from '@joobq/sdk'` |
| Ruby | `joobq-sdk` (RubyGems) | `gem install joobq-sdk` | `require "joobq"` |
| Go | `github.com/azutoolkit/joobq-sdk-go` | `go get github.com/azutoolkit/joobq-sdk-go@v0.1.0` | `joobq "github.com/azutoolkit/joobq-sdk-go"` |
| Rust | `joobq-sdk` (crates.io) | `cargo add joobq-sdk` | `use joobq::...` |
| Java | `io.joobq:joobq-sdk` (Maven Central) | Maven/Gradle dependency `io.joobq:joobq-sdk:0.1.0` | `import io.joobq.JoobQClient;` |
| PHP | `joobq/sdk` (Packagist) | `composer require joobq/sdk` | `use JoobQ\JoobQClient;` |
| .NET | `JoobQ.Sdk` (NuGet) | `dotnet add package JoobQ.Sdk` | `using JoobQ;` |

Each package's version is the SDK version (`SdkGenerator::SDK_VERSION` in `src/services/sdk_generator.cr`), the same for all 8. Before a version is on a registry, or to pin an unreleased change, copy `sdks/<language>` from the joobqui repository into your project and reference it by path, as `examples/polyglot-demo/<language>` does (Rust: `joobq-sdk = { path = "vendor/joobq-sdk/rust" }`; Go: a `replace` directive). The examples on this page import the copy in `vendor/joobq-sdk/<language>`; with the registry package, import the package name from the table instead.

Every SDK worker needs the gateway's address and the SDK token. A self-hosted JoobQUI server serves the gateway once its own `JOOBQUI_SDK_TOKEN` is set (else it answers `503 sdk_token_not_configured`) and accepts that value as the Bearer token; the calls run with the operator role:

```bash
export JOOBQ_GATEWAY_URL=http://127.0.0.1:8080   # the JoobQUI server
export JOOBQUI_SDK_TOKEN=...                       # the server's JOOBQUI_SDK_TOKEN
```

Setting up the server and a first worker end to end: [Self-Hosted Setup](../how-to/deploy-licensed-self-hosted.md). Where your handlers run, at-least-once delivery, checkpoints and why the SDKs use the gateway: [How Workers Run Your Code](../explanation/how-workers-run-your-code.md).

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

// Enqueue sends the definition's queue, retries and sealed fields; DelayMs parks it in the delayed set.
// jid, err := FraudRiskAssessmentJob.Enqueue(ctx, client, payload, joobq.EnqueueOptions{DelayMs: 60_000})
```
{% endcode %}
{% endtab %}

{% tab title="🦀 Rust" %}
{% code title="src/fraud_risk_job.rs" lineNumbers="true" %}
```rust
use joobq::{json, EnqueueOptions, ExecutionContext, JobDef, Value};

pub struct App;

impl App {
    pub fn score_transaction(&self, payload: &Value, tenant_id: Option<&Value>) -> joobq::Result<Value> {
        Ok(json!({"tenant": tenant_id, "risk_score": 0.1, "card": payload["card_last4"]}))
    }
}

pub fn fraud_risk_job() -> JobDef<App> {
    JobDef::new("FraudRiskAssessmentJob", "billing-rust", |payload: Value, ctx: &ExecutionContext<App>| {
        ctx.app.score_transaction(&payload, ctx.context.get("tenant_id"))
    })
    .retries(3)
    .encrypted_fields(vec!["card_last4".to_string()])
}

// client.enqueue(&fraud_risk_job(), json!({"card_last4": "4242"}), EnqueueOptions { delay_ms: 60_000, ..Default::default() })?;
```
{% endcode %}
{% endtab %}

{% tab title="☕ Java" %}
{% code title="src/main/java/com/acme/FraudRiskJob.java" lineNumbers="true" %}
```java
package com.acme;

import io.joobq.JoobQClient.JobDefinition;
import java.util.Map;

public final class FraudRiskJob {
    public interface App {
        Map<String, Object> scoreTransaction(Object payload, Object tenantId);
    }

    // Payloads are plain Java values: Map, List, String, Long, Double, Boolean.
    public static final JobDefinition<App> FRAUD_JOB = JobDefinition.<App>of("FraudRiskAssessmentJob", "billing-java", 3,
        (payload, ctx) -> ctx.app().scoreTransaction(payload, ctx.context().get("tenant_id"))
    ).encryptedFields("card_last4");

    // client.enqueue(FRAUD_JOB, Map.of("card_last4", "4242"), EnqueueOptions.delay(60_000));

    private FraudRiskJob() {}
}
```
{% endcode %}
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
`$client->enqueue(FraudRiskAssessmentJob::class, $payload, ['delay_ms' => 60000])` (or `$ctx->enqueue(...)` inside a handler) sends the class's queue, retries and sealed fields.
{% endhint %}
{% endtab %}

{% tab title="🟣 .NET" %}
{% code title="Jobs/FraudRiskAssessmentJob.cs" lineNumbers="true" %}
```csharp
using System.Text.Json.Nodes;
using System.Threading.Tasks;
using JoobQ;

public sealed class AppContext
{
    public Task<object?> ScoreTransactionAsync(JsonNode? payload, JsonNode? tenantId) =>
        Task.FromResult<object?>(new { tenant_id = tenantId?.GetValue<string>(), risk_score = 0.1 });
}

public static class FraudJobs
{
    // The payload is a System.Text.Json node; return any serializable object.
    public static readonly JobDefinition<AppContext> FraudRiskAssessmentJob = JobDefinition<AppContext>.Define(
        name: "FraudRiskAssessmentJob",
        queue: "billing-dotnet",
        retries: 3,
        encryptedFields: new[] { "card_last4" },
        perform: (payload, ctx) => ctx.App.ScoreTransactionAsync(payload, ctx.Context.GetValueOrDefault("tenant_id")));

    // await client.EnqueueAsync(FraudRiskAssessmentJob, new { card_last4 = "4242" }, new EnqueueOptions(DelayMs: 60_000));
}
```
{% endcode %}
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
JobDef::new("FraudRiskAssessmentJob", "billing-rust", |payload: Value, ctx: &ExecutionContext<App>| {
    if payload["card_last4"] == "0000" {
        // Straight to the dead letter queue (and compensation in a workflow); Error::new(..) is retried.
        return Err(joobq::Error::non_retryable("Card expired or flagged as stolen"));
    }
    ctx.app.score_transaction(&payload, ctx.context.get("tenant_id"))
})
```
{% endcode %}
{% endtab %}

{% tab title="☕ Java" %}
{% code title="NonRetryableException in Java" lineNumbers="true" %}
```java
JobDefinition<App> job = JobDefinition.<App>of("FraudRiskAssessmentJob", "billing-java", 3, (payload, ctx) -> {
    if ("0000".equals(((Map<?, ?>) payload).get("card_last4"))) {
        throw new NonRetryableException("Card expired or flagged as stolen");
    }
    return ctx.app().scoreTransaction(payload, ctx.context().get("tenant_id"));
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
if (payload?["card_last4"]?.GetValue<string>() == "0000")
{
    throw new NonRetryableException("Card expired or flagged as stolen");
}
return await ctx.App.ScoreTransactionAsync(payload, ctx.Context.GetValueOrDefault("tenant_id"));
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
use joobq::{input, json, output, reference, retry_policy, Compensation, ExecutionContext, StepOptions, Value, Workflow};

type Ctx = ExecutionContext<Checkout>;

pub fn order_checkout() -> Workflow<Checkout> {
    Workflow::new("OrderCheckoutWorkflow")
        .task_queue("billing-rust")
        .step_with("reserve_inventory", |inp: Value, ctx: &Ctx| ctx.app.reserve_stock(&inp["sku"], 1), StepOptions {
            input: json!({"order_id": input(Some("order_id")), "sku": input(Some("sku")), "customer_id": reference("input.customer.id")}),
            retry: Some(retry_policy(3, 500, 2.0, 10_000)),
            compensate: Some(Compensation::new(|inp: Value, ctx: &Ctx| ctx.app.release_stock(&inp["reservation_id"]), Some(output("reserve_inventory", None)))),
        })
        .wait_for("manager_approval", "approve", 600_000)
        .step_with("capture_payment", |inp: Value, ctx: &Ctx| ctx.app.capture_payment(&inp["order_id"]), StepOptions {
            input: json!({"order_id": input(Some("order_id")), "reservation_id": output("reserve_inventory", Some("reservation_id"))}),
            compensate: Some(Compensation::new(|inp: Value, ctx: &Ctx| ctx.app.refund_payment(&inp["charge_id"]), None)),
            ..Default::default()
        })
        .timer("cool_down", 2_000)
        .step_with("dispatch_shipment", |inp: Value, ctx: &Ctx| ctx.app.dispatch(inp), StepOptions {
            input: output("capture_payment", None),
            ..Default::default()
        })
}
```
{% endcode %}
{% endtab %}

{% tab title="☕ Java" %}
{% code title="src/main/java/com/acme/OrderCheckout.java" lineNumbers="true" %}
```java
import io.joobq.JoobQClient.DSL;
import io.joobq.JoobQClient.StepOptions;
import io.joobq.JoobQClient.WorkflowBlueprint;
import java.util.Map;

public static final WorkflowBlueprint<Checkout> CHECKOUT_WF = DSL.<Checkout>workflow("OrderCheckoutWorkflow")
    .taskQueue("billing-java")
    .step("reserve_inventory", (inp, ctx) -> ctx.app().reserveStock(((Map<?, ?>) inp).get("sku"), 1),
        StepOptions.<Checkout>input(Map.of("order_id", DSL.input("order_id"), "sku", DSL.input("sku"),
                                           "customer_id", DSL.ref("input.customer.id")))
            .retry(DSL.retryPolicy(3, 500, 2.0, 10_000))
            .compensate(DSL.compensation((inp, ctx) -> ctx.app().releaseStock(inp), DSL.output("reserve_inventory"))))
    .waitFor("manager_approval", "approve", 600_000)
    .step("capture_payment", (inp, ctx) -> ctx.app().capturePayment(inp),
        StepOptions.<Checkout>input(Map.of("order_id", DSL.input("order_id"),
                                           "reservation_id", DSL.output("reserve_inventory", "reservation_id")))
            .compensate(DSL.compensation((inp, ctx) -> ctx.app().refundPayment(inp))))
    .timer("cool_down", 2_000)
    .step("dispatch_shipment", (inp, ctx) -> ctx.app().dispatch(inp), StepOptions.input(DSL.output("capture_payment")));
```
{% endcode %}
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
using JoobQ;

public static class Checkouts
{
    public static readonly WorkflowBlueprint<CheckoutApp> OrderCheckoutWorkflow =
        Dsl.Workflow<CheckoutApp>("OrderCheckoutWorkflow", taskQueue: "billing-dotnet")
            .Step("reserve_inventory", (inp, ctx) => ctx.App.ReserveStockAsync(inp?["sku"]?.GetValue<string>(), 1),
                input: new { order_id = Dsl.Input("order_id"), sku = Dsl.Input("sku"), customer_id = Dsl.Ref("input.customer.id") },
                retry: Dsl.RetryPolicy(attempts: 3, initialMs: 500),
                compensate: Dsl.Compensation<CheckoutApp>((inp, ctx) => ctx.App.ReleaseStockAsync(inp), Dsl.Output("reserve_inventory")))
            .WaitFor("manager_approval", "approve", timeoutMs: 600_000)
            .Step("capture_payment", (inp, ctx) => ctx.App.CapturePaymentAsync(inp),
                input: new { order_id = Dsl.Input("order_id"), reservation_id = Dsl.Output("reserve_inventory", "reservation_id") },
                compensate: Dsl.Compensation<CheckoutApp>((inp, ctx) => ctx.App.RefundPaymentAsync(inp)))
            .Timer("cool_down", forMs: 2_000)
            .Step("dispatch_shipment", (inp, ctx) => ctx.App.DispatchAsync(inp), input: Dsl.Output("capture_payment"));
}
```
{% endcode %}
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
{% code title="Rust references" lineNumbers="true" %}
```rust
// References are JSON strings ("${input.order_id}"), resolved when the step runs.
let spec = json!({
    "order_id": input(Some("order_id")),
    "reservation": output("reserve_inventory", Some("reservation_id")),
    "customer": reference("input.customer.id"),
});
```
{% endcode %}
{% endtab %}

{% tab title="☕ Java" %}
{% code title="Java references" lineNumbers="true" %}
```java
Map<String, Object> spec = Map.of(
    "order_id", DSL.input("order_id"),
    "reservation", DSL.output("reserve_inventory", "reservation_id"),
    "customer", DSL.ref("input.customer.id"));
// .step("capture_payment", handler, StepOptions.input(spec))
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
{% code title=".NET references" lineNumbers="true" %}
```csharp
var spec = new
{
    order_id = Dsl.Input("order_id"),
    reservation = Dsl.Output("reserve_inventory", "reservation_id"),
    customer = Dsl.Ref("input.customer.id"),
};
// .Step("capture_payment", handler, input: spec)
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

{% hint style="info" %}
In the SDKs, `wait_for` and `timer` are durable too: the worker completes its task with a `suspend` and holds no lease while the run waits. The gateway records the step (a signal step shows as waiting in the console), consumes a signal sent before the wait started, and queues the run again when the signal arrives, the timer is due, or the wait's timeout passes (the step then fails with `SignalTimeout`, and the run compensates and fails, as in Crystal).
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
{% code title="Go Flow Control" lineNumbers="true" %}
```go
wf.WaitFor("manager_approval", "approve", 600_000).
	Timer("cool_down", 2_000).
	Parallel(func(b *joobq.WorkflowBlueprint[*App]) {
		b.Step("notify_email", sendEmail).Step("notify_slack", sendSlack)
	})
```
{% endcode %}
{% endtab %}

{% tab title="🦀 Rust" %}
{% code title="Rust Flow Control" lineNumbers="true" %}
```rust
wf.wait_for("manager_approval", "approve", 600_000)
    .timer("cool_down", 2_000)
    .parallel(|b| b.step("notify_email", send_email).step("notify_slack", send_slack))
```
{% endcode %}
{% endtab %}

{% tab title="☕ Java" %}
{% code title="Java Flow Control" lineNumbers="true" %}
```java
wf.waitFor("manager_approval", "approve", 600_000)
  .timer("cool_down", 2_000)
  .parallel(b -> b.step("notify_email", (inp, ctx) -> ctx.app().sendEmail(inp))
                  .step("notify_slack", (inp, ctx) -> ctx.app().sendSlack(inp)));
```
{% endcode %}
{% endtab %}

{% tab title="🐘 PHP" %}
{% code title="PHP Flow Control" lineNumbers="true" %}
```php
<?php
$wf->waitFor(name: 'manager_approval', signal: 'approve', timeoutMs: 600000)
   ->timer(name: 'cool_down', forMs: 2000)
   ->parallel(fn ($b) => $b
       ->step(name: 'notify_email', handler: fn ($inp, $ctx) => $ctx->app->sendEmail($inp))
       ->step(name: 'notify_slack', handler: fn ($inp, $ctx) => $ctx->app->sendSlack($inp)));
```
{% endcode %}

{% hint style="info" %}
PHP has no threads: `parallel` runs its branches one after the other (the output is the same `{child: output}` map).
{% endhint %}
{% endtab %}

{% tab title="🟣 .NET" %}
{% code title=".NET Flow Control" lineNumbers="true" %}
```csharp
wf.WaitFor("manager_approval", "approve", timeoutMs: 600_000)
  .Timer("cool_down", forMs: 2_000)
  .Parallel(b => b.Step("notify_email", (inp, ctx) => ctx.App.SendEmailAsync(inp))
                  .Step("notify_slack", (inp, ctx) => ctx.App.SendSlackAsync(inp)));
```
{% endcode %}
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
  app: BillingApp.new,          # every handler gets it as ctx.app
  concurrency: 8,
  team: "commerce-checkout",
  service_name: "billing-service"
)
worker.register_job(FraudRiskAssessmentJob)
worker.register_workflow(OrderCheckoutWorkflow)
worker.start # polls, runs up to 8 tasks on threads, renews their leases
```
{% endcode %}

SIGTERM or SIGINT stops polling, lets the running tasks finish (30 s by default) and deregisters.
{% endtab %}

{% tab title="🐹 Go" %}
{% code title="Go Worker Registration" lineNumbers="true" %}
```go
client := joobq.NewClient(os.Getenv("JOOBQ_GATEWAY_URL"), os.Getenv("JOOBQUI_SDK_TOKEN"))
client.ServiceName = "billing-service" // JOOBQ_SERVICE_NAME and JOOBQ_TEAM are read by default
worker := joobq.NewWorker[*App](client, "go-worker-1", []string{"billing-go"}, &App{})
worker.Concurrency = 8
worker.RegisterJob(FraudRiskAssessmentJob).RegisterWorkflow(OrderCheckoutWorkflow)
if err := worker.Run(context.Background()); err != nil { // returns after SIGTERM/SIGINT, ctx or worker.Stop()
	log.Fatal(err)
}
```
{% endcode %}

SIGTERM or SIGINT stops polling, lets the running tasks finish (30 s by default) and deregisters. Return errors made with `joobq.Errorf` or `joobq.NewNonRetryableError` to keep the stack of where they happened in the dead letter view.
{% endtab %}

{% tab title="🦀 Rust" %}
{% code title="Rust Worker Registration" lineNumbers="true" %}
```rust
let mut client = JoobQClient::new(env::var("JOOBQ_GATEWAY_URL")?, env::var("JOOBQUI_SDK_TOKEN")?);
client.service_name = Some("billing-service".into());
let mut worker = Worker::new(client, "rs-worker-1", vec!["billing-rust".into()], App);
worker.concurrency = 8;
worker
    .register_job(fraud_risk_job())
    .register_workflow(order_checkout())
    .run()?; // returns after SIGTERM/SIGINT or worker.stop_handle()
```
{% endcode %}

SIGTERM or SIGINT stops polling, lets the running tasks finish (30 s by default) and deregisters. The crate depends on `ureq` (rustls, so `https://` gateways work), `serde_json`, `hmac`, `sha2` and `signal-hook`, all pinned.
{% endtab %}

{% tab title="☕ Java" %}
{% code title="Java Worker Registration" lineNumbers="true" %}
```java
var client = new JoobQClient(System.getenv("JOOBQ_GATEWAY_URL"), System.getenv("JOOBQUI_SDK_TOKEN"));
client.serviceName = "billing-service";
new JoobQWorker<>(client, "java-worker-1", List.of("billing-java"), new BillingApp())
    .concurrency(8)
    .register(FraudRiskJob.FRAUD_JOB)
    .register(CHECKOUT_WF)
    .run(); // returns after SIGTERM/SIGINT or stop(); the process exits 0
```
{% endcode %}

SIGTERM or SIGINT stops polling, lets the running tasks finish (30 s by default) and deregisters. The SDK has no dependencies (its JSON codec is built in).
{% endtab %}

{% tab title="🐘 PHP" %}
{% code title="PHP Worker Registration" lineNumbers="true" %}
```php
<?php
$client = new JoobQClient((string) getenv('JOOBQ_GATEWAY_URL'), (string) getenv('JOOBQUI_SDK_TOKEN'));
$worker = new JoobQWorker($client, 'php-worker-1', ['billing-php'], new BillingApp(), serviceName: 'billing-service');
$worker->registerJob(FraudRiskAssessmentJob::class)->registerWorkflow($checkoutWf);
$worker->run(); // returns after SIGTERM/SIGINT (pcntl) or stop()
```
{% endcode %}

SIGTERM or SIGINT stops polling, lets the running tasks finish (30 s by default) and deregisters. PHP runs one task at a time and renews its lease from a forked child; run more processes for more throughput.
{% endtab %}

{% tab title="🟣 .NET" %}
{% code title=".NET Worker Registration" lineNumbers="true" %}
```csharp
var client = new JoobQClient(
    Environment.GetEnvironmentVariable("JOOBQ_GATEWAY_URL")!,
    Environment.GetEnvironmentVariable("JOOBQUI_SDK_TOKEN")!) { ServiceName = "billing-service" };
await new JoobQWorker<AppContext>(client, "dotnet-worker-1", new[] { "billing-dotnet" }, new AppContext()) { Concurrency = 8 }
    .Register(FraudJobs.FraudRiskAssessmentJob)
    .Register(Checkouts.OrderCheckoutWorkflow)
    .RunAsync(); // returns after SIGTERM/SIGINT, the token, or Stop()
```
{% endcode %}

SIGTERM or SIGINT stops polling, lets the running tasks finish (30 s by default) and deregisters.
{% endtab %}
{% endtabs %}

---

## Publishing the SDKs (maintainers)

`.github/workflows/sdk-release.yml` publishes all 8 packages when the tag `sdk-v<SDK_VERSION>` is pushed. It builds each package with `script/sdk-package <language>` (which also installs it into a fresh project and compiles the README's worker example), runs the 13 conformance scenarios, then publishes to each registry that is set up and skips the others with a notice. Pull requests that touch the SDKs run the build and install check as a dry run.

| Registry | How the workflow authenticates | Set up once |
| :--- | :--- | :--- |
| PyPI, npm, crates.io, RubyGems, NuGet | Trusted publishing (OIDC, environment `sdk-release`) | Add `azutoolkit/joobqui`, workflow `sdk-release.yml`, environment `sdk-release` as the trusted publisher; set the variable `SDK_PUBLISH_PYPI` / `_NPM` / `_CRATES` / `_RUBYGEMS` / `_NUGET` to `true` (NuGet also `NUGET_USER`) |
| Maven Central | `MAVEN_CENTRAL_USERNAME`, `MAVEN_CENTRAL_PASSWORD`, `MAVEN_GPG_PRIVATE_KEY`, `MAVEN_GPG_PASSPHRASE` | Verify the `io.joobq` namespace in the Central Portal |
| Go, Packagist | `SDK_MIRROR_TOKEN` (and `PACKAGIST_USERNAME`, `PACKAGIST_TOKEN`) | Create the public repositories `azutoolkit/joobq-sdk-go` and `azutoolkit/joobq-sdk-php`: this repository is private, and both registries read public git repositories |

To release: raise `SDK_VERSION`, regenerate (`bin/joobqui-selfhosted sdk:generate`), merge, then `git tag sdk-v<version> && git push origin sdk-v<version>`.

