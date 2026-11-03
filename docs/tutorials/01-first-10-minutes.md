---
description: >-
  Install the JoobQ SDK in your Crystal application, connect your worker to
  JoobQUI, enqueue your first background job, and recover a dead letter.
icon: rocket
---

# 1. Quickstart: Connect Your App & Run Your First Job

In this 10-minute quickstart, you will integrate **JoobQ** into your Crystal application, connect your environment to the **JoobQUI Console**, enqueue a background job, and see how JoobQUI helps you recover failed jobs with a single click.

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
### Add `joobq` to Your Application's `shard.yml`

In your Crystal application project, add `joobq` (and `joobq_pro` if you also want durable workflows and console schema publishing) to your `shard.yml`:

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
{% endstep %}

{% step %}
### Define a Background Job in Your Application

Create a job struct in your application (for example, `src/jobs/welcome_email_job.cr`). Every JoobQ job includes `JoobQ::Job`, declares its target `@queue` and `@retries`, and implements `#perform`:

{% code title="src/jobs/welcome_email_job.cr" lineNumbers="true" %}
```crystal
require "joobq"

struct WelcomeEmailJob
  include JoobQ::Job

  @queue   = "emails"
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

{% hint style="success" %}
**Automatic Secret Redaction**: Notice `@api_token` above? Because its field name contains `token`, JoobQUI automatically masks its value as `[REDACTED]` in every console view, WebSocket stream, and CSV/JSON export — with zero extra configuration!
{% endhint %}
{% endstep %}

{% step %}
### Configure Your Worker & Publish Job Schemas to JoobQUI

In your worker bootstrap file (`src/worker.cr`), configure your `"emails"` queue and enable `JoobQPro::JobRegistryPublisher` so the JoobQUI Console automatically discovers your job types and their example JSON payloads:

{% code title="src/worker.cr" lineNumbers="true" %}
```crystal
require "joobq"
require "joobq_pro"
require "./jobs/welcome_email_job"

JoobQ.configure do
  queue "emails", 10, WelcomeEmailJob
end

# Publish job schemas to Redis so JoobQUI Console can enqueue & validate them
registry = JoobQPro::JobRegistry.new
registry.register(WelcomeEmailJob, example: {
  "recipient"     => JSON::Any.new("alex@acme.io"),
  "customer_name" => JSON::Any.new("Alex Rivera"),
})
JoobQPro::JobRegistryPublisher.new(registry).start
JoobQPro::OperationsPublisher.new.start

JoobQ.start
```
{% endcode %}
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

You can enqueue `WelcomeEmailJob` from anywhere in your application code (such as an HTTP controller or CLI):

{% code title="src/controllers/signup_controller.cr" %}
```crystal
# Enqueue immediately
WelcomeEmailJob.new(
  recipient: "alex@acme.io",
  customer_name: "Alex Rivera",
  api_token: "sk_live_secret_99"
).enqueue

# Or schedule for 5 minutes from now
WelcomeEmailJob.new(recipient: "alex@acme.io", customer_name: "Alex Rivera")
  .enqueue(delay: 5.minutes)
```
{% endcode %}

Watch the **Overview** and **Queues → `emails`** pages in JoobQUI update in real time over WebSockets as your worker processes the job!
{% endstep %}

{% step %}
### Simulate a Failure & Redrive from Dead Letters

Now enqueue a job that triggers a failure (`recipient: "fail@bounce.test"`):

```crystal
WelcomeEmailJob.new(recipient: "fail@bounce.test", customer_name: "Bounce Test").enqueue
```

1. In JoobQUI, open **Dead letters** (`/ui/dlq`) in the left sidebar.
2. Click the failed `WelcomeEmailJob` row to inspect the exception (`SMTP gateway timeout for fail@bounce.test`), retry count, and redacted payload (`"api_token": "[REDACTED]"`).
3. Click **Redrive** to reset its retry counter and send it right back to the `emails` queue!
{% endstep %}
{% endstepper %}

---

## 🎉 What's Next?

Now that your application is enqueuing jobs and connected to JoobQUI, let's build a multi-step **Durable Workflow & Saga** that survives process crashes and automatically compensates on failure:

➡️ **[Tutorial 2: Build a Durable Workflow & Saga in Your App](02-your-first-durable-workflow.md)**
