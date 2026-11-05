---
description: >-
  Install the JoobQ SDK in your Crystal application, connect your worker to
  JoobQUI, enqueue your first background job, and recover a dead letter.
icon: rocket
---

# 1. Quickstart: Connect Your App & Run Your First Job

In this 10-minute quickstart, you will integrate **JoobQ** into your application, connect your environment to the **JoobQUI Console**, enqueue a background job, and see how JoobQUI helps you recover failed jobs with a single click. Every code step is shown in all 9 languages: Crystal workers use the JoobQ shards and your Redis directly; the other 8 SDKs talk to the JoobQUI SDK gateway (`/api/v1/sdk`) with the SDK token, and the gateway writes to the same Redis.

```mermaid
stateDiagram-v2
    direction LR
    [*] --> Waiting: Your App Enqueues Job
    Waiting --> Processing: Your Worker Claims Job
    Processing --> Completed: perform succeeds
    Processing --> Retrying: perform raises error
    Retrying --> Processing: Exponential backoff
    Retrying --> DeadLetter: Retries exhausted
    DeadLetter --> Waiting: Operator clicks Redrive in JoobQUI
    Completed --> [*]
```

---

## 🛠️ Follow the Steps

{% stepper %}
{% step %}
### Add JoobQ to Your Application

In a Crystal application, add `joobq` (and `joobq_pro` if you also want durable workflows) to your `shard.yml`:

{% code title="shard.yml" lineNumbers="true" %}
```yaml
dependencies:
  joobq:
    github: azutoolkit/joobq
  joobq_pro:
    github: azutoolkit/joobq-pro
```
{% endcode %}

Install your shards:

```bash
shards install
```

For Python, TypeScript, Ruby, Go, Rust, Java, PHP or .NET, copy the SDK from `sdks/<language>` in the joobqui repository into `vendor/joobq-sdk/<language>` (none is on a package registry yet; the website's SDK installation page has every language's setup), and give the worker the gateway's address and the SDK token (a self-hosted JoobQUI server serves the gateway once its own `JOOBQUI_SDK_TOKEN` is set, and accepts that value as the Bearer token):

```bash
export JOOBQ_GATEWAY_URL=http://127.0.0.1:8080   # the JoobQUI server
export JOOBQUI_SDK_TOKEN=...                       # the server's JOOBQUI_SDK_TOKEN
```
{% endstep %}

{% step %}
### Define a Background Job in Your Application

Create a job in your application (for example, `src/jobs/welcome_email_job.cr`). Every job names its target queue (`emails`) and its retry count, and implements `perform`:

{% tabs %}
{% tab title="💎 Crystal" %}
{% code title="src/jobs/welcome_email_job.cr" lineNumbers="true" %}
```crystal
require "joobq"

struct WelcomeEmailJob
  include JoobQ::Job

  @queue = "emails"
  @retries = 3

  property recipient : String
  property customer_name : String
  property api_token : String = ""

  def initialize(@recipient : String, @customer_name : String, @api_token : String = "")
  end

  def perform
    raise "SMTP gateway timeout for #{@recipient}" if @recipient.ends_with?("@bounce.test")
    Log.info { "Delivered welcome email to #{@recipient} (#{@customer_name})" }
  end
end
```
{% endcode %}
{% endtab %}

{% tab title="🐍 Python" %}
{% code title="jobs/welcome_email_job.py" lineNumbers="true" %}
```python
import logging

from joobq import ExecutionContext, Job

log = logging.getLogger(__name__)


class WelcomeEmailJob(Job):
    queue = "emails"
    retries = 3

    @staticmethod
    def perform(payload, ctx: ExecutionContext):
        recipient = payload["recipient"]
        if recipient.endswith("@bounce.test"):
            raise RuntimeError(f"SMTP gateway timeout for {recipient}")
        log.info("Delivered welcome email to %s (%s)", recipient, payload["customer_name"])
```
{% endcode %}
{% endtab %}

{% tab title="🟦 TypeScript" %}
{% code title="src/jobs/welcomeEmailJob.ts" lineNumbers="true" %}
```typescript
import { defineJob } from '../../vendor/joobq-sdk/typescript/index.ts'

export interface WelcomeEmail {
  recipient: string
  customer_name: string
  api_token?: string
}

export const WelcomeEmailJob = defineJob<Record<string, unknown>, WelcomeEmail>({
  name: 'WelcomeEmailJob',
  queue: 'emails',
  retries: 3,
  perform(payload) {
    if (payload.recipient.endsWith('@bounce.test')) {
      throw new Error(`SMTP gateway timeout for ${payload.recipient}`)
    }
    console.log(`Delivered welcome email to ${payload.recipient} (${payload.customer_name})`)
  },
})
```
{% endcode %}
{% endtab %}

{% tab title="💎 Ruby" %}
{% code title="app/jobs/welcome_email_job.rb" lineNumbers="true" %}
```ruby
require_relative "../../vendor/joobq-sdk/ruby/lib/joobq"

class WelcomeEmailJob
  include JoobQ::Job

  queue "emails"
  retries 3

  def self.perform(payload, _ctx)
    recipient = payload.fetch("recipient")
    raise "SMTP gateway timeout for #{recipient}" if recipient.end_with?("@bounce.test")

    puts "Delivered welcome email to #{recipient} (#{payload["customer_name"]})"
  end
end
```
{% endcode %}
{% endtab %}

{% tab title="🐹 Go" %}
{% code title="welcome_email_job.go" lineNumbers="true" %}
```go
package main

import (
	"fmt"
	"log"
	"strings"

	joobq "github.com/azutoolkit/joobq-sdk-go"
)

// App holds what your handlers need (database pools, mail clients, ...).
type App struct{}

var WelcomeEmailJob = joobq.DefineJob[*App]("WelcomeEmailJob", joobq.JobOptions{
	Queue:   "emails",
	Retries: 3,
}, func(payload map[string]any, ec *joobq.ExecutionContext[*App]) (any, error) {
	recipient, _ := payload["recipient"].(string)
	if strings.HasSuffix(recipient, "@bounce.test") {
		return nil, fmt.Errorf("SMTP gateway timeout for %s", recipient)
	}
	log.Printf("Delivered welcome email to %s (%v)", recipient, payload["customer_name"])
	return nil, nil
})
```
{% endcode %}
{% endtab %}

{% tab title="🦀 Rust" %}
{% code title="src/jobs.rs" lineNumbers="true" %}
```rust
use joobq::{ExecutionContext, JobDef};

/// What your handlers need (database pools, mail clients, ...).
pub struct App;

pub fn welcome_email_job() -> JobDef<App> {
    // The handler gets the payload as JSON text: parse it with the JSON crate you use.
    JobDef::new("WelcomeEmailJob", "emails", |payload: &str, _ctx: &mut ExecutionContext<App>| {
        if payload.contains("@bounce.test") {
            return Err(format!("SMTP gateway timeout: {payload}"));
        }
        println!("Delivered welcome email: {payload}");
        Ok("{}".to_string())
    })
    .retries(3)
}
```
{% endcode %}
{% endtab %}

{% tab title="☕ Java" %}
{% code title="src/main/java/com/acme/WelcomeEmailJob.java" lineNumbers="true" %}
```java
package com.acme;

import io.joobq.JoobQClient.JobDefinition;

public final class WelcomeEmailJob {
    /** What your handlers need (database pools, mail clients, ...). */
    public record App() {}

    // The handler gets the payload as JSON text: parse it with the JSON library you use.
    public static final JobDefinition<App> JOB = JobDefinition.of("WelcomeEmailJob", "emails", 3, (payloadJson, ctx) -> {
        if (payloadJson.contains("@bounce.test")) {
            throw new IllegalStateException("SMTP gateway timeout: " + payloadJson);
        }
        System.out.println("Delivered welcome email: " + payloadJson);
        return "{}";
    });

    private WelcomeEmailJob() {}
}
```
{% endcode %}
{% endtab %}

{% tab title="🐘 PHP" %}
{% code title="src/Jobs/WelcomeEmailJob.php" lineNumbers="true" %}
```php
<?php

declare(strict_types=1);

namespace Acme\Jobs;

use JoobQ\ExecutionContext;
use JoobQ\Job;

final class WelcomeEmailJob extends Job
{
    public static string $queue = 'emails';
    public static int $retries = 3;

    public static function perform(array $payload, ExecutionContext $ctx): mixed
    {
        $recipient = (string) ($payload['recipient'] ?? '');
        if (str_ends_with($recipient, '@bounce.test')) {
            throw new \RuntimeException("SMTP gateway timeout for {$recipient}");
        }
        error_log("Delivered welcome email to {$recipient} ({$payload['customer_name']})");
        return null;
    }
}
```
{% endcode %}
{% endtab %}

{% tab title="🟣 .NET" %}
{% code title="Jobs/WelcomeEmailJob.cs" lineNumbers="true" %}
```csharp
using System;
using System.Text.Json;
using System.Threading.Tasks;
using JoobQ;

/// <summary>What your handlers need (database pools, mail clients, ...).</summary>
public sealed record App;

public static class WelcomeEmailJob
{
    public static readonly JobDefinition<App> Job = JobDefinition<App>.Define(
        name: "WelcomeEmailJob",
        queue: "emails",
        retries: 3,
        perform: (payloadJson, ctx) =>
        {
            using var doc = JsonDocument.Parse(payloadJson);
            var recipient = doc.RootElement.GetProperty("recipient").GetString() ?? "";
            if (recipient.EndsWith("@bounce.test"))
                throw new InvalidOperationException($"SMTP gateway timeout for {recipient}");
            Console.WriteLine($"Delivered welcome email to {recipient}");
            return Task.FromResult<object?>(null);
        });
}
```
{% endcode %}
{% endtab %}
{% endtabs %}

{% hint style="success" %}
**Automatic Secret Redaction**: Notice `api_token`? Because its field name contains `token`, JoobQUI automatically masks its value as `[REDACTED]` in every console view, WebSocket stream, and CSV/JSON export — with zero extra configuration, whichever language enqueued the job.
{% endhint %}
{% endstep %}

{% step %}
### Configure and Start Your Worker

In your worker bootstrap file, attach the job to the `"emails"` queue and start processing. A Crystal worker configures the queue with `JoobQ.configure` and runs it with `JoobQ.forge`; its heartbeat (`JoobQ::WorkerRegistry`) lists it with its queues on the console's **Workers** page. An SDK worker registers the job, which subscribes it to the job's queue, and registers itself with the gateway, which lists it there too:

{% tabs %}
{% tab title="💎 Crystal" %}
{% code title="src/worker.cr" lineNumbers="true" %}
```crystal
require "joobq"
require "./jobs/welcome_email_job"

JoobQ.configure do
  queue "emails", 10, WelcomeEmailJob
end

# Heartbeat this process so the JoobQUI Workers page lists it with its queues
JoobQ::WorkerRegistry.new.start

JoobQ.forge
```
{% endcode %}
{% endtab %}

{% tab title="🐍 Python" %}
{% code title="worker.py" lineNumbers="true" %}
```python
import os

from joobq import JoobQClient, JoobQWorker

from jobs.welcome_email_job import WelcomeEmailJob

client = JoobQClient(os.environ["JOOBQ_GATEWAY_URL"], os.environ["JOOBQUI_SDK_TOKEN"])
worker = JoobQWorker(client, "emails-worker-1", service_name="signup-service")
worker.register_job(WelcomeEmailJob)  # subscribes the worker to the "emails" queue
worker.start()  # registers with the gateway, then polls for tasks
```
{% endcode %}
{% endtab %}

{% tab title="🟦 TypeScript" %}
{% code title="src/worker.ts" lineNumbers="true" %}
```typescript
import { JoobQClient, JoobQWorker } from '../vendor/joobq-sdk/typescript/index.ts'
import { WelcomeEmailJob } from './jobs/welcomeEmailJob.ts'

const client = new JoobQClient(process.env.JOOBQ_GATEWAY_URL!, process.env.JOOBQUI_SDK_TOKEN!)
const worker = new JoobQWorker(client, { workerId: 'emails-worker-1', serviceName: 'signup-service' })
worker.registerJob(WelcomeEmailJob) // subscribes the worker to the "emails" queue
await worker.start() // registers with the gateway, then polls for tasks
```
{% endcode %}
{% endtab %}

{% tab title="💎 Ruby" %}
{% code title="worker.rb" lineNumbers="true" %}
```ruby
require_relative "vendor/joobq-sdk/ruby/lib/joobq"
require_relative "app/jobs/welcome_email_job"

worker_id = "emails-worker-1"
client = JoobQ::Client.new(gateway_url: ENV.fetch("JOOBQ_GATEWAY_URL"), token: ENV.fetch("JOOBQUI_SDK_TOKEN"))
worker = JoobQ::Worker.new(client: client, worker_id: worker_id, service_name: "signup-service")
worker.register_job(WelcomeEmailJob) # subscribes the worker to the "emails" queue

# JoobQ::Worker has no run loop of its own: register, then poll and hand each task to the worker
client.register_worker(worker_id: worker_id, task_queues: worker.task_queues, service_name: "signup-service")
loop do
  tasks = client.poll_tasks(worker_id: worker_id, task_queues: worker.task_queues, max_tasks: 4)
  tasks.empty? ? sleep(0.5) : tasks.each { |task| worker.process_task(task) }
end
```
{% endcode %}
{% endtab %}

{% tab title="🐹 Go" %}
{% code title="main.go" lineNumbers="true" %}
```go
package main

import (
	"context"
	"os"
	"time"

	joobq "github.com/azutoolkit/joobq-sdk-go"
)

func main() {
	ctx := context.Background()
	workerID := "emails-worker-1"
	client := joobq.NewClient(os.Getenv("JOOBQ_GATEWAY_URL"), os.Getenv("JOOBQUI_SDK_TOKEN"))
	client.ServiceName = "signup-service"

	worker := joobq.NewWorker[*App](client, workerID, nil, &App{})
	worker.RegisterJob(WelcomeEmailJob) // subscribes the worker to the "emails" queue

	// The Go worker has no run loop of its own: register, then poll and hand each task to the worker
	_ = client.RegisterWorker(ctx, workerID, worker.TaskQueues, 4)
	for {
		tasks, err := client.PollTasks(ctx, workerID, worker.TaskQueues, 4, 0)
		if err != nil || len(tasks) == 0 {
			time.Sleep(500 * time.Millisecond)
			continue
		}
		for _, task := range tasks {
			_ = worker.ProcessTask(ctx, task)
		}
	}
}
```
{% endcode %}
{% endtab %}

{% tab title="🦀 Rust" %}
{% code title="src/main.rs" lineNumbers="true" %}
```rust
mod jobs;

use joobq::JoobQClient;
use std::env;

fn main() {
    let client = JoobQClient::new(
        env::var("JOOBQ_GATEWAY_URL").expect("JOOBQ_GATEWAY_URL"),
        env::var("JOOBQUI_SDK_TOKEN").expect("JOOBQUI_SDK_TOKEN"),
    );
    let job = jobs::welcome_email_job();

    // The crate builds the gateway's request bodies; send them with your HTTP client,
    // with `Authorization: <auth_header()>`.
    let url = client.endpoint("/api/v1/sdk/tasks/poll");
    let body = JoobQClient::poll_tasks_body("emails-worker-1", &job.queue, 4, 5_000);
    println!("POST {url} {body}");
}
```
{% endcode %}

{% hint style="info" %}
The Rust SDK has no HTTP transport and no worker loop yet: it gives you `JobDef`, `Workflow`, `ExecutionContext` and the request bodies (`poll_tasks_body`, `complete_task_body`, `fail_task_body`). Register the worker with `POST /api/v1/sdk/workers/register`, poll with the body above, run `(job.handler)(payload, &mut ctx)` for each task, and report with `complete_task_body` or `fail_task_body`.
{% endhint %}
{% endtab %}

{% tab title="☕ Java" %}
{% code title="src/main/java/com/acme/Worker.java" lineNumbers="true" %}
```java
package com.acme;

import io.joobq.JoobQClient;
import java.util.List;

public final class Worker {
    public static void main(String[] args) throws Exception {
        JoobQClient client = new JoobQClient(System.getenv("JOOBQ_GATEWAY_URL"), System.getenv("JOOBQUI_SDK_TOKEN"));
        List<String> queues = List.of(WelcomeEmailJob.JOB.getQueue());

        client.registerWorker("emails-worker-1", queues, 4);
        String polled = client.pollTasks("emails-worker-1", queues, 4, 5_000);
        System.out.println(polled); // the gateway's JSON: {"tasks": [...]}
    }
}
```
{% endcode %}

{% hint style="info" %}
The Java SDK has no worker loop yet: `registerWorker` and `pollTasks` return the gateway's raw JSON. Parse `tasks` with your JSON library, call `WelcomeEmailJob.JOB.getHandler()` with each task's payload and an `ExecutionContext`, and report with `completeTask` or `failTask`. Re-register at least every 30 seconds so the worker stays listed.
{% endhint %}
{% endtab %}

{% tab title="🐘 PHP" %}
{% code title="worker.php" lineNumbers="true" %}
```php
<?php

declare(strict_types=1);

require_once __DIR__ . '/vendor/joobq-sdk/php/src/JoobQClient.php';
require_once __DIR__ . '/src/Jobs/WelcomeEmailJob.php';

use Acme\Jobs\WelcomeEmailJob;
use JoobQ\JoobQClient;
use JoobQ\JoobQWorker;

$workerId = 'emails-worker-1';
$queues = [WelcomeEmailJob::$queue];
$client = new JoobQClient((string) getenv('JOOBQ_GATEWAY_URL'), (string) getenv('JOOBQUI_SDK_TOKEN'));
$worker = new JoobQWorker($client, $workerId, $queues);
$worker->registerJob(WelcomeEmailJob::class);

// JoobQWorker has no run loop of its own: register, then poll and hand each task to the worker
$client->registerWorker($workerId, $queues, 4, 'poll', null, 'signup-service');
while (true) {
    $tasks = $client->pollTasks($workerId, $queues, 4);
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
{% code title="Program.cs" lineNumbers="true" %}
```csharp
using System;
using JoobQ;

var client = new JoobQClient(
    Environment.GetEnvironmentVariable("JOOBQ_GATEWAY_URL")!,
    Environment.GetEnvironmentVariable("JOOBQUI_SDK_TOKEN")!);
var queues = new[] { WelcomeEmailJob.Job.Queue };

await client.RegisterWorkerAsync("emails-worker-1", queues, concurrency: 4);
var polled = await client.PollTasksAsync("emails-worker-1", queues, maxTasks: 4, timeoutMs: 5000);
Console.WriteLine(polled); // the gateway's JSON: {"tasks": [...]}
```
{% endcode %}

{% hint style="info" %}
The .NET SDK has no worker loop yet: `RegisterWorkerAsync` and `PollTasksAsync` return the gateway's raw JSON. Parse `tasks` with `System.Text.Json`, call `WelcomeEmailJob.Job.Perform` with each task's payload and an `ExecutionContext<App>`, and report with `CompleteTaskAsync` or `FailTaskAsync`. Re-register at least every 30 seconds so the worker stays listed.
{% endhint %}
{% endtab %}
{% endtabs %}
{% endstep %}

{% step %}
### Connect Your Environment to JoobQUI

Open the **JoobQUI Console**:

{% tabs %}
{% tab title="☁️ JoobQUI Cloud" %}
1. Sign in to your JoobQUI Cloud workspace and click **Connect environment** in the sidebar.
2. Choose **Private Operations Agent** (recommended for production VPCs) or **Direct Redis TLS/ACL**, and connect the Redis instance your worker is using.
3. Want to explore immediately before connecting your own Redis? Click **Explore the demo** (`?demo=1`) on the sign-in screen!
{% endtab %}

{% tab title="🏠 Self-Hosted / Local Docker" %}
Run the JoobQUI console locally pointed at the same Redis instance as your application worker:

```bash
docker run --rm -p 8080:8080 \
  -e REDIS_URL="redis://host.docker.internal:6379/0" \
  -e DATABASE_URL="postgres://postgres@host.docker.internal:5432/joobqui_dev" \
  -e SESSION_SECRET="$(openssl rand -hex 32)" \
  ghcr.io/azutoolkit/joobqui-selfhosted:latest
```

Then open `http://localhost:8080/ui/` in your browser.
{% endtab %}
{% endtabs %}
{% endstep %}

{% step %}
### Enqueue a Job from Your App (or the Console)

You can enqueue `WelcomeEmailJob` from anywhere in your application code (such as an HTTP controller or CLI). An SDK client sends the job to the gateway, which puts it on the `emails` queue:

{% tabs %}
{% tab title="💎 Crystal" %}
{% code title="src/controllers/signup_controller.cr" %}
```crystal
# Enqueue immediately
WelcomeEmailJob.enqueue(
  recipient: "alex@acme.io",
  customer_name: "Alex Rivera",
  api_token: "sk_live_secret_99"
)

# Or schedule for 5 minutes from now
WelcomeEmailJob.delay(for: 5.minutes, recipient: "alex@acme.io", customer_name: "Alex Rivera")
```
{% endcode %}
{% endtab %}

{% tab title="🐍 Python" %}
{% code title="signup.py" %}
```python
import os

from joobq import JoobQClient

from jobs.welcome_email_job import WelcomeEmailJob

client = JoobQClient(os.environ["JOOBQ_GATEWAY_URL"], os.environ["JOOBQUI_SDK_TOKEN"])

# Enqueue immediately
WelcomeEmailJob.enqueue(client, {
    "recipient": "alex@acme.io",
    "customer_name": "Alex Rivera",
    "api_token": "sk_live_secret_99",
})

# Or schedule for 5 minutes from now
WelcomeEmailJob.enqueue(client, {"recipient": "alex@acme.io", "customer_name": "Alex Rivera"}, delay_ms=5 * 60_000)
```
{% endcode %}
{% endtab %}

{% tab title="🟦 TypeScript" %}
{% code title="src/signup.ts" %}
```typescript
import { JoobQClient } from '../vendor/joobq-sdk/typescript/index.ts'
import { WelcomeEmailJob } from './jobs/welcomeEmailJob.ts'

export const client = new JoobQClient(process.env.JOOBQ_GATEWAY_URL!, process.env.JOOBQUI_SDK_TOKEN!)

// Enqueue immediately
await client.enqueue(WelcomeEmailJob, {
  recipient: 'alex@acme.io',
  customer_name: 'Alex Rivera',
  api_token: 'sk_live_secret_99',
})

// Or schedule for 5 minutes from now
await client.enqueue(WelcomeEmailJob, { recipient: 'alex@acme.io', customer_name: 'Alex Rivera' }, { delayMs: 5 * 60_000 })
```
{% endcode %}
{% endtab %}

{% tab title="💎 Ruby" %}
{% code title="app/controllers/signup_controller.rb" %}
```ruby
require_relative "../jobs/welcome_email_job"

client = JoobQ::Client.new(gateway_url: ENV.fetch("JOOBQ_GATEWAY_URL"), token: ENV.fetch("JOOBQUI_SDK_TOKEN"))

# Enqueue immediately
WelcomeEmailJob.enqueue(client, {
  "recipient" => "alex@acme.io",
  "customer_name" => "Alex Rivera",
  "api_token" => "sk_live_secret_99"
})

# Or schedule for 5 minutes from now
WelcomeEmailJob.enqueue(client, { "recipient" => "alex@acme.io", "customer_name" => "Alex Rivera" }, delay_ms: 5 * 60_000)
```
{% endcode %}
{% endtab %}

{% tab title="🐹 Go" %}
{% code title="signup.go" %}
```go
package main

import (
	"context"

	joobq "github.com/azutoolkit/joobq-sdk-go"
)

func enqueueWelcomeEmail(ctx context.Context, client *joobq.Client) error {
	job := joobq.EnqueueJobInput{Queue: WelcomeEmailJob.Queue, JobType: WelcomeEmailJob.Name, MaxRetries: WelcomeEmailJob.Retries}

	// Enqueue immediately
	now := job
	now.Payload = map[string]any{"recipient": "alex@acme.io", "customer_name": "Alex Rivera", "api_token": "sk_live_secret_99"}
	if _, err := client.EnqueueJob(ctx, now); err != nil {
		return err
	}

	// Or schedule for 5 minutes from now
	later := job
	later.Payload = map[string]any{"recipient": "alex@acme.io", "customer_name": "Alex Rivera"}
	later.DelayMs = 5 * 60_000
	_, err := client.EnqueueJob(ctx, later)
	return err
}
```
{% endcode %}
{% endtab %}

{% tab title="🦀 Rust" %}
{% code title="src/signup.rs" %}
```rust
use joobq::JoobQClient;

/// The body of `POST /api/v1/sdk/jobs`; send it with your HTTP client.
pub fn welcome_email_body() -> String {
    let job = crate::jobs::welcome_email_job();
    JoobQClient::enqueue_job_body(
        &job.queue,
        &job.name,
        r#"{"recipient":"alex@acme.io","customer_name":"Alex Rivera","api_token":"sk_live_secret_99"}"#,
        "{}",
        job.retries,
    )
}
```
{% endcode %}

{% hint style="info" %}
Delayed enqueue is not in the Rust SDK yet: `enqueue_job_body` has no `delay_ms`. The gateway accepts it: add `"delay_ms": 300000` to the JSON body you send to `POST /api/v1/sdk/jobs`.
{% endhint %}
{% endtab %}

{% tab title="☕ Java" %}
{% code title="src/main/java/com/acme/Signup.java" %}
```java
package com.acme;

import io.joobq.JoobQClient;

public final class Signup {
    public static String enqueueWelcomeEmail(JoobQClient client) throws Exception {
        return client.enqueueJob(
            WelcomeEmailJob.JOB.getQueue(),
            WelcomeEmailJob.JOB.getName(),
            "{\"recipient\":\"alex@acme.io\",\"customer_name\":\"Alex Rivera\",\"api_token\":\"sk_live_secret_99\"}",
            WelcomeEmailJob.JOB.getRetries());
    }

    private Signup() {}
}
```
{% endcode %}

{% hint style="info" %}
Delayed enqueue is not in the Java SDK yet: `enqueueJob` sends no `delay_ms`. The gateway accepts it: post `"delay_ms": 300000` in the body of `POST /api/v1/sdk/jobs` with your own HTTP call.
{% endhint %}
{% endtab %}

{% tab title="🐘 PHP" %}
{% code title="src/signup.php" %}
```php
<?php

declare(strict_types=1);

use Acme\Jobs\WelcomeEmailJob;
use JoobQ\JoobQClient;

$client = new JoobQClient((string) getenv('JOOBQ_GATEWAY_URL'), (string) getenv('JOOBQUI_SDK_TOKEN'));

// Enqueue immediately
$client->enqueueJob(WelcomeEmailJob::$queue, WelcomeEmailJob::jobName(), [
    'recipient' => 'alex@acme.io',
    'customer_name' => 'Alex Rivera',
    'api_token' => 'sk_live_secret_99',
], ['max_retries' => WelcomeEmailJob::$retries]);

// Or schedule for 5 minutes from now
$client->enqueueJob(WelcomeEmailJob::$queue, WelcomeEmailJob::jobName(), [
    'recipient' => 'alex@acme.io',
    'customer_name' => 'Alex Rivera',
], ['max_retries' => WelcomeEmailJob::$retries, 'delay_ms' => 5 * 60_000]);
```
{% endcode %}
{% endtab %}

{% tab title="🟣 .NET" %}
{% code title="Signup.cs" %}
```csharp
using System.Threading.Tasks;
using JoobQ;

public static class Signup
{
    public static Task<string> EnqueueWelcomeEmailAsync(JoobQClient client) =>
        client.EnqueueJobAsync(
            WelcomeEmailJob.Job.Queue,
            WelcomeEmailJob.Job.Name,
            new { recipient = "alex@acme.io", customer_name = "Alex Rivera", api_token = "sk_live_secret_99" },
            WelcomeEmailJob.Job.Retries);
}
```
{% endcode %}

{% hint style="info" %}
Delayed enqueue is not in the .NET SDK yet: `EnqueueJobAsync` sends no `delay_ms`. The gateway accepts it: post `"delay_ms": 300000` in the body of `POST /api/v1/sdk/jobs` with your own `HttpClient` call.
{% endhint %}
{% endtab %}
{% endtabs %}

Watch the **Overview** and **Queues → `emails`** pages in JoobQUI update in real time over WebSockets as your worker processes the job!
{% endstep %}

{% step %}
### Simulate a Failure & Redrive from Dead Letters

Now enqueue a job that triggers a failure (`recipient: "fail@bounce.test"`):

{% tabs %}
{% tab title="💎 Crystal" %}
```crystal
WelcomeEmailJob.enqueue(recipient: "fail@bounce.test", customer_name: "Bounce Test")
```
{% endtab %}

{% tab title="🐍 Python" %}
```python
WelcomeEmailJob.enqueue(client, {"recipient": "fail@bounce.test", "customer_name": "Bounce Test"})
```
{% endtab %}

{% tab title="🟦 TypeScript" %}
```typescript
await client.enqueue(WelcomeEmailJob, { recipient: 'fail@bounce.test', customer_name: 'Bounce Test' })
```
{% endtab %}

{% tab title="💎 Ruby" %}
```ruby
WelcomeEmailJob.enqueue(client, { "recipient" => "fail@bounce.test", "customer_name" => "Bounce Test" })
```
{% endtab %}

{% tab title="🐹 Go" %}
```go
_, err := client.EnqueueJob(ctx, joobq.EnqueueJobInput{
	Queue: WelcomeEmailJob.Queue, JobType: WelcomeEmailJob.Name, MaxRetries: WelcomeEmailJob.Retries,
	Payload: map[string]any{"recipient": "fail@bounce.test", "customer_name": "Bounce Test"},
})
```
{% endtab %}

{% tab title="🦀 Rust" %}
```rust
let job = jobs::welcome_email_job();
let body = JoobQClient::enqueue_job_body(&job.queue, &job.name, r#"{"recipient":"fail@bounce.test","customer_name":"Bounce Test"}"#, "{}", job.retries);
```
{% endtab %}

{% tab title="☕ Java" %}
```java
client.enqueueJob("emails", "WelcomeEmailJob", "{\"recipient\":\"fail@bounce.test\",\"customer_name\":\"Bounce Test\"}", 3);
```
{% endtab %}

{% tab title="🐘 PHP" %}
```php
<?php
$client->enqueueJob('emails', 'WelcomeEmailJob', ['recipient' => 'fail@bounce.test', 'customer_name' => 'Bounce Test'], ['max_retries' => 3]);
```
{% endtab %}

{% tab title="🟣 .NET" %}
```csharp
await client.EnqueueJobAsync("emails", "WelcomeEmailJob", new { recipient = "fail@bounce.test", customer_name = "Bounce Test" }, 3);
```
{% endtab %}
{% endtabs %}

1. In JoobQUI, open **Dead letters** (`/ui/dlq`) in the left sidebar.
2. Click the failed `WelcomeEmailJob` row to inspect the exception (`SMTP gateway timeout for fail@bounce.test`), retry count, and redacted payload (`"api_token": "[REDACTED]"`).
3. Click **Redrive** to reset its retry counter and send it right back to the `emails` queue!
{% endstep %}
{% endstepper %}

---

## 🎉 What's Next?

Now that your application is enqueuing jobs and connected to JoobQUI, let's build a multi-step **Durable Workflow & Saga** that survives process crashes and automatically compensates on failure:

➡️ **[Tutorial 2: Build a Durable Workflow & Saga in Your App](02-your-first-durable-workflow.md)**
