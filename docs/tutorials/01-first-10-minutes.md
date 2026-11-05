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
use joobq::{json, Error, ExecutionContext, JobDef, Value};

/// What your handlers need (database pools, mail clients, ...).
pub struct App;

pub fn welcome_email_job() -> JobDef<App> {
    JobDef::new("WelcomeEmailJob", "emails", |payload: Value, _ctx: &ExecutionContext<App>| {
        let recipient = payload["recipient"].as_str().unwrap_or_default();
        if recipient.ends_with("@bounce.test") {
            return Err(Error::new(format!("SMTP gateway timeout for {recipient}")));
        }
        println!("Delivered welcome email to {recipient}");
        Ok(json!({"delivered": recipient}))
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
import java.util.Map;

public final class WelcomeEmailJob {
    /** What your handlers need (database pools, mail clients, ...). */
    public record App() {}

    // The payload is plain Java values (Map, List, String, Long, Double, Boolean).
    public static final JobDefinition<App> JOB = JobDefinition.<App>of("WelcomeEmailJob", "emails", 3, (payload, ctx) -> {
        String recipient = String.valueOf(((Map<?, ?>) payload).get("recipient"));
        if (recipient.endsWith("@bounce.test")) {
            throw new IllegalStateException("SMTP gateway timeout for " + recipient);
        }
        System.out.println("Delivered welcome email to " + recipient);
        return Map.of("delivered", recipient);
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
using System.Threading.Tasks;
using JoobQ;

/// <summary>What your handlers need (database pools, mail clients, ...).</summary>
public sealed record App;

public static class WelcomeEmailJob
{
    // The payload is a System.Text.Json node.
    public static readonly JobDefinition<App> Job = JobDefinition<App>.Define(
        name: "WelcomeEmailJob",
        queue: "emails",
        retries: 3,
        perform: (payload, ctx) =>
        {
            var recipient = payload?["recipient"]?.GetValue<string>() ?? "";
            if (recipient.EndsWith("@bounce.test"))
                throw new InvalidOperationException($"SMTP gateway timeout for {recipient}");
            Console.WriteLine($"Delivered welcome email to {recipient}");
            return Task.FromResult<object?>(new { delivered = recipient });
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

client = JoobQ::Client.new(gateway_url: ENV.fetch("JOOBQ_GATEWAY_URL"), token: ENV.fetch("JOOBQUI_SDK_TOKEN"))
worker = JoobQ::Worker.new(client: client, worker_id: "emails-worker-1", service_name: "signup-service")
worker.register_job(WelcomeEmailJob) # subscribes the worker to the "emails" queue
worker.start # registers, polls and runs tasks until SIGTERM/SIGINT
```
{% endcode %}
{% endtab %}

{% tab title="🐹 Go" %}
{% code title="main.go" lineNumbers="true" %}
```go
package main

import (
	"context"
	"log"
	"os"

	joobq "github.com/azutoolkit/joobq-sdk-go"
)

func main() {
	client := joobq.NewClient(os.Getenv("JOOBQ_GATEWAY_URL"), os.Getenv("JOOBQUI_SDK_TOKEN"))
	client.ServiceName = "signup-service"

	worker := joobq.NewWorker[*App](client, "emails-worker-1", nil, &App{})
	worker.RegisterJob(WelcomeEmailJob) // subscribes the worker to the "emails" queue
	// Registers, polls and runs tasks until SIGTERM/SIGINT
	if err := worker.Run(context.Background()); err != nil {
		log.Fatal(err)
	}
}
```
{% endcode %}
{% endtab %}

{% tab title="🦀 Rust" %}
{% code title="src/main.rs" lineNumbers="true" %}
```rust
mod jobs;

use joobq::{JoobQClient, Worker};
use std::env;

fn main() {
    let mut client = JoobQClient::new(
        env::var("JOOBQ_GATEWAY_URL").expect("JOOBQ_GATEWAY_URL"),
        env::var("JOOBQUI_SDK_TOKEN").expect("JOOBQUI_SDK_TOKEN"),
    );
    client.service_name = Some("signup-service".into());
    // Registers, polls and runs tasks until SIGTERM/SIGINT
    Worker::new(client, "emails-worker-1", vec![], jobs::App)
        .register_job(jobs::welcome_email_job())
        .run()
        .expect("worker");
}
```
{% endcode %}
{% endtab %}

{% tab title="☕ Java" %}
{% code title="src/main/java/com/acme/Worker.java" lineNumbers="true" %}
```java
package com.acme;

import io.joobq.JoobQClient;
import io.joobq.JoobQClient.JoobQWorker;
import java.util.List;

public final class Worker {
    public static void main(String[] args) throws Exception {
        JoobQClient client = new JoobQClient(System.getenv("JOOBQ_GATEWAY_URL"), System.getenv("JOOBQUI_SDK_TOKEN"));
        client.serviceName = "signup-service";
        // Registers, polls and runs tasks until SIGTERM/SIGINT
        new JoobQWorker<>(client, "emails-worker-1", List.of(), new WelcomeEmailJob.App())
            .register(WelcomeEmailJob.JOB)
            .run();
    }
}
```
{% endcode %}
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

$client = new JoobQClient((string) getenv('JOOBQ_GATEWAY_URL'), (string) getenv('JOOBQUI_SDK_TOKEN'));
$worker = new JoobQWorker($client, 'emails-worker-1', [], null, serviceName: 'signup-service');
$worker->registerJob(WelcomeEmailJob::class); // subscribes the worker to the "emails" queue
$worker->run(); // registers, polls and runs tasks (one at a time) until SIGTERM/SIGINT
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
    Environment.GetEnvironmentVariable("JOOBQUI_SDK_TOKEN")!) { ServiceName = "signup-service" };

// Registers, polls and runs tasks until SIGTERM/SIGINT
await new JoobQWorker<App>(client, "emails-worker-1", Array.Empty<string>(), new App())
    .Register(WelcomeEmailJob.Job)
    .RunAsync();
```
{% endcode %}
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
use joobq::{json, EnqueueOptions, JoobQClient};

pub fn enqueue_welcome_email(client: &JoobQClient) -> joobq::Result<String> {
    let job = crate::jobs::welcome_email_job();
    let payload = json!({"recipient": "alex@acme.io", "customer_name": "Alex Rivera", "api_token": "sk_live_secret_99"});
    // Enqueue immediately; `delay_ms: 5 * 60_000` schedules it for 5 minutes from now
    client.enqueue(&job, payload, EnqueueOptions::default())
}
```
{% endcode %}
{% endtab %}

{% tab title="☕ Java" %}
{% code title="src/main/java/com/acme/Signup.java" %}
```java
package com.acme;

import io.joobq.JoobQClient;
import io.joobq.JoobQClient.EnqueueOptions;
import java.util.Map;

public final class Signup {
    public static String enqueueWelcomeEmail(JoobQClient client) throws Exception {
        Map<String, Object> payload = Map.of("recipient", "alex@acme.io", "customer_name", "Alex Rivera", "api_token", "sk_live_secret_99");
        // Enqueue immediately; EnqueueOptions.delay(5 * 60_000) schedules it for 5 minutes from now
        return client.enqueue(WelcomeEmailJob.JOB, payload, new EnqueueOptions());
    }

    private Signup() {}
}
```
{% endcode %}
{% endtab %}

{% tab title="🐘 PHP" %}
{% code title="src/signup.php" %}
```php
<?php

declare(strict_types=1);

use Acme\Jobs\WelcomeEmailJob;
use JoobQ\JoobQClient;

$client = new JoobQClient((string) getenv('JOOBQ_GATEWAY_URL'), (string) getenv('JOOBQUI_SDK_TOKEN'));

// Enqueue immediately (the class gives the queue, retries and sealed fields)
$client->enqueue(WelcomeEmailJob::class, [
    'recipient' => 'alex@acme.io',
    'customer_name' => 'Alex Rivera',
    'api_token' => 'sk_live_secret_99',
]);

// Or schedule for 5 minutes from now
$client->enqueue(WelcomeEmailJob::class, ['recipient' => 'alex@acme.io', 'customer_name' => 'Alex Rivera'], ['delay_ms' => 5 * 60_000]);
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
    // Enqueue immediately; new EnqueueOptions(DelayMs: 5 * 60_000) schedules it for 5 minutes from now
    public static Task<string> EnqueueWelcomeEmailAsync(JoobQClient client) =>
        client.EnqueueAsync(WelcomeEmailJob.Job,
            new { recipient = "alex@acme.io", customer_name = "Alex Rivera", api_token = "sk_live_secret_99" });
}
```
{% endcode %}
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
_, err := WelcomeEmailJob.Enqueue(ctx, client, map[string]any{"recipient": "fail@bounce.test", "customer_name": "Bounce Test"}, joobq.EnqueueOptions{})
```
{% endtab %}

{% tab title="🦀 Rust" %}
```rust
client.enqueue(&jobs::welcome_email_job(), json!({"recipient": "fail@bounce.test", "customer_name": "Bounce Test"}), EnqueueOptions::default())?;
```
{% endtab %}

{% tab title="☕ Java" %}
```java
client.enqueue(WelcomeEmailJob.JOB, Map.of("recipient", "fail@bounce.test", "customer_name", "Bounce Test"), new EnqueueOptions());
```
{% endtab %}

{% tab title="🐘 PHP" %}
```php
<?php
$client->enqueue(WelcomeEmailJob::class, ['recipient' => 'fail@bounce.test', 'customer_name' => 'Bounce Test']);
```
{% endtab %}

{% tab title="🟣 .NET" %}
```csharp
await client.EnqueueAsync(WelcomeEmailJob.Job, new { recipient = "fail@bounce.test", customer_name = "Bounce Test" });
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
