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

*Reference · JoobQUI*

JoobQ workers run in 10 languages: **Crystal**, **Python**, **TypeScript** (Node.js), **Ruby**, **Go**, **Rust**, **Java**, **PHP**, **.NET** (C#) and **Elixir**. Crystal workers use the JoobQ and JoobQ Pro shards and talk to your Redis directly. The other 9 SDKs (`sdks/<language>` in the joobqui repository) talk to the JoobQUI SDK gateway (`/api/v1/sdk`) with the SDK token: they enqueue jobs, start and signal workflows, poll tasks, heartbeat, and complete or fail tasks with a stack trace.

The SDKs share one vocabulary (a job's `queue` and `retries`, sealed fields, `NonRetryableError` / `NonRetryableException`, `workflow`, `step`, `compensation`, `retry_policy`, `input` / `output` / `ref`) and one contract (`templates/sdks/CONTRACT.md`). `script/sdk-conformance` runs the same 39 scenarios through each language (a scenario a language cannot take part in is reported as not applicable) against a real server and checks the outcome through the console API.

### Pro features and licensing

The SDKs carry no licence check: every feature runs on the server. **Jobs are Core** — enqueue, delayed enqueue, poll, heartbeat, complete and fail work on any deployment, with no licence. **Workflows are JoobQ Pro** — starting a run, registering a blueprint, signalling and reading runs drive the joobq-pro engine, so they need a valid Pro licence on the deployment. So do `rate_limit`, Pro batches (`create_batch`, `get_batch`) and the two unique-job release modes (`until_executing`, `until_executed`); `register_schedule` registers job schedules only (Core), workflow schedules are made in the console (the paid key that arrives with the licence check-in, or the organization's trial key in `JOOBQ_PRO_LICENSE`). Without one those routes answer **`402 pro_required`** and `GET /api/v1/capabilities` reports `features.pro: false`; your job workers keep running. There are no developer keys: a paid key comes with a licensed deployment's check-in, a 14-day trial key once per organization, and a Pro key works only for the deployment and organization it was issued to. See the licensing guide and `JOOBQ_PRO_LICENSE` in the configuration reference.

Elixir is not in the table below: its README, [sdks/elixir/README.md](../../sdks/elixir/README.md), says what its SDK covers (jobs, workers,
schedules, Pro batches and rate limits, the workflow client and worker-side workflows built with `JoobQ.Workflow`).

| | Crystal | Python | TypeScript | Ruby | Go | Rust | Java | PHP | .NET |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| Define and enqueue jobs, delayed enqueue | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ |
| Sealed fields (from the job's definition) | ✅ in the worker | ✅ by the gateway | ✅ by the gateway | ✅ by the gateway | ✅ by the gateway | ✅ by the gateway | ✅ by the gateway | ✅ by the gateway | ✅ by the gateway |
| Worker run loop, lease renewal, graceful shutdown | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ process pool (pcntl) | ✅ |
| Workflow steps, retries, compensation | ✅ engine | ✅ engine | ✅ engine | ✅ engine | ✅ engine | ✅ engine | ✅ engine | ✅ engine | ✅ engine |
| `only_if`, `child`, continue-as-new, compensation on waits | ✅ engine | ✅ engine | ✅ engine | ✅ engine | ✅ engine | ✅ engine | ✅ engine | ✅ engine | ✅ engine |
| Updates, cancellation scopes, change gates | ✅ engine | coming | coming | coming | coming | coming | coming | coming | coming |
| Step input references | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ |
| Durable `wait_for` / `timer` | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ |
| `parallel` / `sequence` | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ a process per branch (pcntl) | ✅ |
| Queries (`POST /workflows/:id/query`) | ✅ engine | ✅ by the server | ✅ by the server | ✅ by the server | ✅ by the server | ✅ by the server | ✅ by the server | ✅ by the server | ✅ by the server |
| Whole structure in the console graph | ✅ | ✅ blueprint | ✅ blueprint | ✅ blueprint | ✅ blueprint | ✅ blueprint | ✅ blueprint | ✅ blueprint | ✅ blueprint |
| Resume after a worker dies | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ |

*Engine*: with a Pro key the joobq-pro engine on the server conducts every SDK workflow as it does a Crystal one. The gateway compiles the blueprint into an engine definition; the engine decides every step (dependencies, retries with backoff, compensation, signal waits, timers, the workflow timeout) and sends each step to a worker of the blueprint's task queue as its own leased task, which the worker runs once and completes or fails like a job. A worker that dies holding a step loses its lease, which fails that attempt as retryable (`LeaseExpired`): the step runs again only if it declares retries. Waits and timers hold no worker. *coming*: not in the SDK blueprints at this release (Crystal workflows have them). A Crystal job raises `JoobQ::NonRetryableError` to go to the dead letters without its remaining retries. *Blueprint*: at start an SDK worker sends each workflow's structure (nodes, references, retry, compensation, queries) to the gateway, versioned by its content hash; the console shows an SDK run's steps from it, also those that have not run yet, and the server answers its queries from the run's input and step outputs, without asking a worker (see `templates/sdks/CONTRACT.md`).

---

## 0. Installation

Install commands for all nine languages are on one page: [SDKs: install and connect](https://www.joobq.io/docs/develop/) (registry packages: **Roadmap**, joobqui #40). Every SDK worker needs `JOOBQ_GATEWAY_URL` (the JoobQUI origin) and `JOOBQUI_SDK_TOKEN` (the server's token).

---

## 1. Job Definition & Sealed Fields

A JoobQ background job represents a unit of asynchronous work executed by worker processes. Every job definition declares:
- **`queue`**: The destination queue name (e.g. `billing-crystal`, `billing-python`).
- **`retries`**: The maximum number of retry attempts before moving failing jobs to the Dead-Letter Queue (DLQ).
- **Sealed fields**: Sensitive payload keys (such as `card_last4`) encrypted with AES-256-GCM before they reach Redis. A Crystal worker seals them itself (`encrypted_property`); for the SDKs the gateway seals the fields the client lists in `encrypt_fields`, with the server's `JOOBQUI_PAYLOAD_KEYS` (see [Encrypt sensitive job fields](../how-to/seal-sensitive-job-payloads.md)).
- **`perform(payload, ctx)`**: The handler, which receives the (opened) payload and the execution context: `ctx.context` is the request context (tenant, region, trace) propagated with the job. The worker runs inside your booted application, so the handler uses the application's own services directly.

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

from billing.services import fraud_engine  # your application's own service, built at boot


class FraudRiskAssessmentJob(Job):
    queue = "billing-python"
    retries = 3
    encrypted_fields = ["card_last4"]

    @staticmethod
    def perform(payload, ctx: ExecutionContext):
        return fraud_engine.score_transaction(payload, ctx.context.get("tenant_id"))
```
{% endcode %}
{% endtab %}

{% tab title="🟦 TypeScript" %}
{% code title="src/jobs/fraudRiskJob.ts" lineNumbers="true" %}
```typescript
import { defineJob } from '../../vendor/joobq-sdk/typescript/index.ts'
import { fraudEngine } from '../services/fraud.ts' // your application's own service, built at boot

export const FraudRiskAssessmentJob = defineJob<Record<string, unknown>>({
  name: 'FraudRiskAssessmentJob',
  queue: 'billing-typescript',
  retries: 3,
  encryptedFields: ['card_last4'],
  async perform(payload, ctx) {
    return await fraudEngine.scoreTransaction(payload, ctx.context.tenant_id)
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

  # Billing.fraud_engine is your application's own service, built at boot.
  def self.perform(payload, ctx)
    Billing.fraud_engine.score_transaction(payload, ctx.context["tenant_id"])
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

// FraudEngine is your application's own service; fraud is built once when the process boots.
type FraudEngine struct{}

func (FraudEngine) Score(payload map[string]any, tenantID any) (any, error) {
	return map[string]any{"tenant_id": tenantID, "risk_score": 0.1}, nil
}

var fraud = FraudEngine{}

var FraudRiskAssessmentJob = joobq.DefineJob("FraudRiskAssessmentJob", joobq.JobOptions{
	Queue:           "billing-go",
	Retries:         3,
	EncryptedFields: []string{"card_last4"},
}, func(payload map[string]any, ec *joobq.ExecutionContext) (any, error) {
	return fraud.Score(payload, ec.Meta["tenant_id"])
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

/// Your application's own service, built once when the process boots.
pub struct FraudEngine;

static FRAUD: FraudEngine = FraudEngine;

impl FraudEngine {
    pub fn score_transaction(&self, payload: &Value, tenant_id: Option<&Value>) -> joobq::Result<Value> {
        Ok(json!({"tenant": tenant_id, "risk_score": 0.1, "card": payload["card_last4"]}))
    }
}

pub fn fraud_risk_job() -> JobDef {
    JobDef::new("FraudRiskAssessmentJob", "billing-rust", |payload: Value, ctx: &ExecutionContext| {
        FRAUD.score_transaction(&payload, ctx.context.get("tenant_id"))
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
    /** Your application's own service, built once when the process boots. */
    static final FraudEngine FRAUD = new FraudEngine();

    public static final class FraudEngine {
        Map<String, Object> scoreTransaction(Object payload, Object tenantId) {
            return Map.of("tenant_id", String.valueOf(tenantId), "risk_score", 0.1);
        }
    }

    // Payloads are plain Java values: Map, List, String, Long, Double, Boolean.
    public static final JobDefinition FRAUD_JOB = JobDefinition.of("FraudRiskAssessmentJob", "billing-java", 3,
        (payload, ctx) -> FRAUD.scoreTransaction(payload, ctx.context().get("tenant_id"))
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

use Acme\Services\FraudEngine; // your application's own service, built at boot
use JoobQ\ExecutionContext;
use JoobQ\Job;

final class FraudRiskAssessmentJob extends Job
{
    public static string $queue = 'billing-php';
    public static int $retries = 3;
    public static array $encryptedFields = ['card_last4'];

    public static function perform(array $payload, ExecutionContext $ctx): mixed
    {
        return FraudEngine::instance()->scoreTransaction($payload, $ctx->context['tenant_id'] ?? null);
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

public sealed class FraudEngine
{
    /// <summary>Your application's own service, built once when the process boots.</summary>
    public static readonly FraudEngine Instance = new();

    public Task<object?> ScoreTransactionAsync(JsonNode? payload, JsonNode? tenantId) =>
        Task.FromResult<object?>(new { tenant_id = tenantId?.GetValue<string>(), risk_score = 0.1 });
}

public static class FraudJobs
{
    // The payload is a System.Text.Json node; return any serializable object.
    public static readonly JobDefinition FraudRiskAssessmentJob = JobDefinition.Define(
        name: "FraudRiskAssessmentJob",
        queue: "billing-dotnet",
        retries: 3,
        encryptedFields: new[] { "card_last4" },
        perform: (payload, ctx) => FraudEngine.Instance.ScoreTransactionAsync(payload, ctx.Context.GetValueOrDefault("tenant_id")));

    // await client.EnqueueAsync(FraudRiskAssessmentJob, new { card_last4 = "4242" }, new EnqueueOptions(DelayMs: 60_000));
}
```
{% endcode %}
{% endtab %}
{% endtabs %}

---

## 2. Workflow nodes

The same nodes exist in every SDK, with each language's naming (`templates/sdks/CONTRACT.md`):

| Node | Behaviour |
|------|-----------|
| `step(name, activity, input:, retry:, compensate:)` | Runs the activity with its resolved input. The engine retries a failed attempt by `retry` (attempts, initial delay, backoff, maximum, `non_retryable` error types); `timeout_ms`, `heartbeat_ms` and `schedule_to_start_ms` bound one attempt. |
| `wait_for(name, signal:, timeout_ms:)` | Durable wait for a signal (below). Its output is the signal's payload. |
| `timer(name, for_ms:)` | Durable wait for a time (below). Its output is `{"timer": name, "fired_at": ms}`. |
| `parallel { ... }` | Runs the children concurrently (threads, goroutines, tasks or promises; PHP forks a process per branch, see below); its output is `{child: output}`. |
| `sequence { ... }` | Runs the children in order; its output is `{child: output}`. |
| `query(name, ref)` | Declares a query, answered by the server from the run's input and step outputs. |
| `child(name, workflow, input:)` | Starts another registered workflow and waits for it; its output is the child run's output. `input` holds references only. The engine neither retries nor times out a child: `retry` and `timeout_ms` on a child are refused. |
| `only_if:` (on a step, wait, timer or child) | The node runs only when the reference is truthy; otherwise it is skipped. The reference may only read nodes that run before it. |
| `continue_as_new(input:, only_if:, max_runs:, max_events:)` (on the workflow) | Closes the run as `continued_as_new` when it ends and starts a fresh run of the same workflow. |

A step that raises the language's `NonRetryableError` / `NonRetryableException` fails without its remaining retries.

## 3. Running workers

A worker runs inside your application: boot the application, then start the worker in a process of its own, headless,
the way Sidekiq runs a Rails app in worker mode. Handlers use the application's own singletons and dependency injection;
no SDK carries an application object. The request context the producer attached is the per-job state, the counterpart
of Rails' `CurrentAttributes`, which Sidekiq can carry with a job (opt-in in Sidekiq 7).

| Language   | Start a worker                                               | Request context in a handler |
|------------|--------------------------------------------------------------|------------------------------|
| Python     | `JoobQWorker(client, id, queues).start()`                    | `ctx.context`                |
| TypeScript | `new JoobQWorker(client, { workerId, taskQueues }).start()`  | `ctx.context`                |
| Ruby       | `JoobQ::Worker.new(client:, worker_id:, task_queues:).start` | `ctx.context`                |
| Go         | `joobq.NewWorker(client, id, queues).Run(ctx)`               | `ec.Meta`                    |
| Rust       | `Worker::new(client, id, queues).run()`                      | `ctx.context`                |
| Java       | `new JoobQWorker(client, id, queues).run()`                  | `ctx.context()`              |
| PHP        | `(new JoobQWorker($client, $id, $queues))->run()`            | `$ctx->context`              |
| .NET       | `await new JoobQWorker(client, id, queues).RunAsync()`       | `ctx.Context`                |

---

## 4. Worker Registration & Execution Startup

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
const worker = new JoobQWorker(client, {
  workerId: 'ts-worker-1',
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
worker := joobq.NewWorker(client, "go-worker-1", []string{"billing-go"})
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
let mut worker = Worker::new(client, "rs-worker-1", vec!["billing-rust".into()]);
worker.concurrency = 8;
worker
    .register_job(fraud_risk_job())
    .register_workflow(order_checkout())
    .run()?; // returns after SIGTERM/SIGINT or worker.stop_handle()
```
{% endcode %}

SIGTERM or SIGINT stops polling, lets the running tasks finish (30 s by default) and deregisters. The crate depends on `ureq` (rustls, so `https://` gateways work), `serde`, `serde_json` and `signal-hook`, all pinned.
{% endtab %}

{% tab title="☕ Java" %}
{% code title="Java Worker Registration" lineNumbers="true" %}
```java
var client = new JoobQClient(System.getenv("JOOBQ_GATEWAY_URL"), System.getenv("JOOBQUI_SDK_TOKEN"));
client.serviceName = "billing-service";
new JoobQWorker(client, "java-worker-1", List.of("billing-java"))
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
$worker = new JoobQWorker($client, 'php-worker-1', ['billing-php'], serviceName: 'billing-service', concurrency: 4,
    onProcessStart: fn () => Database::reconnect()); // once in each pool process, before it takes tasks
$worker->registerJob(FraudRiskAssessmentJob::class)->registerWorkflow($checkoutWf);
$worker->run(); // returns after SIGTERM/SIGINT (pcntl) or stop()
```
{% endcode %}

SIGTERM or SIGINT stops polling, lets the running tasks finish (30 s by default) and deregisters. Whenever ext-pcntl and ext-posix are loaded (whatever `concurrency` is, 1 included) the worker forks a pool of `concurrency` processes, each running one task at a time; the parent makes every gateway call (polls, lease renewals, acks), hands each task to a free process over a pipe, keeps the worker registered, replaces a process that dies, and on SIGTERM/SIGINT stops polling (the processes ignore the signal), waits for the running tasks (`drainTimeoutMs`), ends the processes and deregisters. The processes share no state: each is a copy of your booted application made at the fork. A connection opened before the fork would be shared by every process, so open connections lazily or in `onProcessStart`, which each process calls once before it takes tasks (like Resque's `after_fork`; its return value is ignored). When the hook throws, that process logs `joobq: onProcessStart failed: <message>` and ends with SIGKILL before it takes a task (your destructors and shutdown functions do not run in it); the parent starts its replacement after a pause that doubles from 0.25 s to 5 s, and after 5 such processes in a row `run()` deregisters and throws a `RuntimeException`. Without ext-pcntl or ext-posix the worker runs one task at a time in its own process, never calls `onProcessStart`, and logs that once when `concurrency` > 1.
{% endtab %}

{% tab title="🟣 .NET" %}
{% code title=".NET Worker Registration" lineNumbers="true" %}
```csharp
var client = new JoobQClient(
    Environment.GetEnvironmentVariable("JOOBQ_GATEWAY_URL")!,
    Environment.GetEnvironmentVariable("JOOBQUI_SDK_TOKEN")!) { ServiceName = "billing-service" };
await new JoobQWorker(client, "dotnet-worker-1", new[] { "billing-dotnet" }) { Concurrency = 8 }
    .Register(FraudJobs.FraudRiskAssessmentJob)
    .Register(Checkouts.OrderCheckoutWorkflow)
    .RunAsync(); // returns after SIGTERM/SIGINT, the token, or Stop()
```
{% endcode %}

SIGTERM or SIGINT stops polling, lets the running tasks finish (30 s by default) and deregisters.
{% endtab %}
{% endtabs %}
