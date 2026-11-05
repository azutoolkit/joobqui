---
description: >-
  Connect your customer workers and Redis to the JoobQUI SaaS Console using a
  Private Operations Service (joobqui-agent) or Direct TLS/ACL Redis with
  Crystal publishers.
icon: plug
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

# Connect Your Workers & Environment

The JoobQUI SaaS Console (`/ui/`) gives your team a single place to sign in, switch organizations and environments, and operate your queues and workflows. Crucially, **the SaaS process never executes your proprietary Crystal job or workflow classes**.

Instead, you can connect each environment (`production`, `staging`, etc.) in one of two ways depending on the operational controls you need:

```mermaid
flowchart TB
    Browser["👩‍💻 Operator Browser · (/ui/ Single Console)"] --> SaaS["☁️ JoobQUI SaaS Control Plane · (Identity, RBAC, Central Audit)"]

    subgraph OptionA["Option A: Private Operations Service (Full Controls)"]
        direction LR
        Agent["🛡️ joobqui-agent · (Verifies 30s signed grants)"]
        RedisA[("Redis · (Queues & Workflows)")]
        ArchiveA[("Workflow Archive · (Local Volume)")]
        Agent --> RedisA
        Agent --> ArchiveA
    end

    subgraph OptionB["Option B: Direct Redis + Worker Publishers (Lightweight)"]
        direction LR
        RedisB[("TLS / ACL Redis · (Bounded Lua reads & controls)")]
        WorkerB["⚙️ Customer Worker · (Publishes schemas & catalogs)"]
        WorkerB -.->|"JobRegistryPublisher · OperationsPublisher"| RedisB
    end

    SaaS -->|"1. Signed HTTPS Proxy · (/v1/environments/:id/console/api/v1)"| Agent
    SaaS -->|"2. Direct TLS + ACL · (/v1/environments/:id/...)"| RedisB
```

| Capability | Option A: Private Operations Service (`joobqui-agent`) | Option B: Direct Redis + Publishers |
| :--- | :--- | :--- |
| **Queues, Jobs & Dead Letters** | Full (pause, resume, clear, resize, retry, delete, bulk redrive/purge, CSV/JSON export) | Core (inspect, enqueue validated jobs, pause/resume queues, single CAS redrive) |
| **Workflows** | Full (start, signal, query, update, cancel, terminate, cancel scope, bulk actions, replay, migrate) | Read-only inspection (run summary + first 25 history events) |
| **Worker Builds** | Read + promote, re-pin, retire | Read-only compatibility sets & live workers |
| **Workflow Archive** | Full archive browse + replay from `JOOBQUI_WORKFLOW_ARCHIVE_DIR` | Read-only published archive metadata (`joobqui:archive:v1`) |
| **Live WebSocket Stream** | Yes (proxied with 5s session/membership re-verification) | Polling & bounded reads |

---

## Choose Your Connection Mode

{% tabs %}
{% tab title="🛡️ Option A: Private Operations Service (joobqui-agent)" %}
Use this mode when you want the complete operational experience—live WebSocket streams, interactive workflow signals/updates, bulk actions, build promotions, and archive replay—while keeping your Redis, encryption keys, and workflow archive inside your private network.

{% stepper %}
{% step %}
### Register the Environment in SaaS

On your SaaS control-plane host, register the environment to obtain its `environment_id`:

{% code title="Terminal" %}
```sh
bin/joobqui register-service ORGANIZATION_UUID production "Production"
```
{% endcode %}

This prints JSON containing your `organization_id` and `environment_id`:

{% code title="Output (JSON)" %}
```json
{
  "organization_id": "0192e5a0-...",
  "environment_id": "0192e5a1-...",
  "status": "pending_service_configuration"
}
```
{% endcode %}
{% endstep %}

{% step %}
### Generate a Shared Operations Secret

Generate a dedicated 32-byte secret for this specific environment:

{% code title="Terminal" %}
```sh
umask 077
openssl rand -hex 32 > /run/secrets/operations-secret
```
{% endcode %}
{% endstep %}

{% step %}
### Configure `joobqui-agent` Beside Your Workers

Deploy `bin/joobqui-agent` (or `Dockerfile.agent`) in the same private network as your Redis and workflow archive, with your custom job and workflow classes compiled in if you use schedules, replay, or migration:

{% code title="Environment & Startup" %}
```sh
JOOBQUI_OPERATIONS_ORGANIZATION_ID=0192e5a0-...
JOOBQUI_OPERATIONS_ENVIRONMENT_ID=0192e5a1-...
JOOBQUI_OPERATIONS_SECRET_FILE=/run/secrets/operations-secret
DATABASE_URL_FILE=/run/secrets/operations-database-url
SESSION_SECRET_FILE=/run/secrets/operations-session-secret
JOOBQUI_SECRETS_KEY_FILE=/run/secrets/notification-encryption-key
REDIS_URL_FILE=/run/secrets/worker-redis-url
HOST=0.0.0.0
PORT=4445
SSL_CERT=/run/secrets/operations-cert.pem
SSL_KEY=/run/secrets/operations-key.pem
CRYSTAL_ENV=production

./bin/joobqui-agent
```
{% endcode %}
{% endstep %}

{% step %}
### Map the Environment on SaaS

Point `JOOBQUI_OPERATIONS_SERVICES_FILE` on the SaaS server to a JSON mapping file and restart SaaS:

{% code title="operations-services.json" lineNumbers="true" %}
```json
[
  {
    "organization_id": "0192e5a0-...",
    "environment_id": "0192e5a1-...",
    "origin": "https://operations.internal:4445",
    "secret_file": "/run/secrets/operations-secret"
  }
]
```
{% endcode %}

{% hint style="warning" %}
Browser callers never see `https://operations.internal:4445` or the secret. Every request from SaaS is signed for that exact HTTP method, path, query, and body hash, expires in **30 seconds**, and cannot be replayed.
{% endhint %}
{% endstep %}
{% endstepper %}
{% endtab %}

{% tab title="⚡ Option B: Direct Redis + Crystal Publishers" %}
If you prefer not to run `joobqui-agent` and only need queue monitoring, job inspection, validated job enqueuing, pause/resume controls, and single-item DLQ redrive, you can connect the SaaS console directly to your TLS/ACL-protected Redis and publish metadata from your Crystal workers.

This option is for Crystal workers, which write to that Redis themselves. Python, TypeScript, Ruby, Go, Rust, Java, PHP and .NET workers never open Redis: they reach it through a JoobQUI server's SDK gateway (`/api/v1/sdk`), so each step below says what their SDK does instead.

{% stepper %}
{% step %}
### Publish Job Schemas (`JobRegistryPublisher`)

Because the SaaS control plane never loads your Crystal code, your worker publishes a JSON Schema for each job class it wants operators or API callers to enqueue:

{% tabs %}
{% tab title="💎 Crystal" %}
{% code title="src/workers/boot.cr" lineNumbers="true" %}
```crystal
require "joobq"
require "./src/services/control_plane/schema_registry"

struct SendInvoiceJob
  include JoobQ::Job

  @queue = "billing"
  @retries = 3
  @max_retries = 3

  property invoice_id : String = ""
  property customer_email : String = ""
  property amount_cents : Int64 = 0_i64

  def initialize
  end

  def initialize(@invoice_id : String, @customer_email : String, @amount_cents : Int64)
  end

  def perform
    # Send invoice...
  end
end

# Inside your worker startup, publish the schema to Redis:
redis = JoobQ::RedisStore.instance.redis
JoobQUI::ControlPlane::JobRegistryPublisher.publish(
  redis,
  SendInvoiceJob,
  queue: "billing",
  retries: 3,
  ttl: 24.hours
)
```
{% endcode %}
{% endtab %}

{% tab title="🐍 Python" %}
{% hint style="info" %}
Job schemas are published by Crystal workers only. Python SDK workers do not write to Redis: they talk to a JoobQUI server's SDK gateway (`/api/v1/sdk`), and `client.register_worker(...)` (or `JoobQWorker.start()`) lists the worker and its queues on the **Workers** page. There is no schema publishing for Python jobs yet, so the console's validated enqueue form does not offer them.
{% endhint %}
{% endtab %}

{% tab title="🟦 TypeScript" %}
{% hint style="info" %}
Job schemas are published by Crystal workers only. TypeScript SDK workers do not write to Redis: they talk to a JoobQUI server's SDK gateway (`/api/v1/sdk`), and `client.registerWorker(...)` (or `JoobQWorker.start()`) lists the worker and its queues on the **Workers** page. There is no schema publishing for TypeScript jobs yet, so the console's validated enqueue form does not offer them.
{% endhint %}
{% endtab %}

{% tab title="💎 Ruby" %}
{% hint style="info" %}
Job schemas are published by Crystal workers only. Ruby SDK workers do not write to Redis: they talk to a JoobQUI server's SDK gateway (`/api/v1/sdk`), and `client.register_worker(...)` lists the worker and its queues on the **Workers** page. There is no schema publishing for Ruby jobs yet, so the console's validated enqueue form does not offer them.
{% endhint %}
{% endtab %}

{% tab title="🐹 Go" %}
{% hint style="info" %}
Job schemas are published by Crystal workers only. Go SDK workers do not write to Redis: they talk to a JoobQUI server's SDK gateway (`/api/v1/sdk`), and `client.RegisterWorker(...)` lists the worker and its queues on the **Workers** page. There is no schema publishing for Go jobs yet, so the console's validated enqueue form does not offer them.
{% endhint %}
{% endtab %}

{% tab title="🦀 Rust" %}
{% hint style="info" %}
Job schemas are published by Crystal workers only. Rust SDK workers do not write to Redis: they talk to a JoobQUI server's SDK gateway (`/api/v1/sdk`), and a `POST /api/v1/sdk/workers/register` request lists the worker and its queues on the **Workers** page. There is no schema publishing for Rust jobs yet, so the console's validated enqueue form does not offer them.
{% endhint %}
{% endtab %}

{% tab title="☕ Java" %}
{% hint style="info" %}
Job schemas are published by Crystal workers only. Java SDK workers do not write to Redis: they talk to a JoobQUI server's SDK gateway (`/api/v1/sdk`), and `client.registerWorker(...)` lists the worker and its queues on the **Workers** page. There is no schema publishing for Java jobs yet, so the console's validated enqueue form does not offer them.
{% endhint %}
{% endtab %}

{% tab title="🐘 PHP" %}
{% hint style="info" %}
Job schemas are published by Crystal workers only. PHP SDK workers do not write to Redis: they talk to a JoobQUI server's SDK gateway (`/api/v1/sdk`), and `$client->registerWorker(...)` lists the worker and its queues on the **Workers** page. There is no schema publishing for PHP jobs yet, so the console's validated enqueue form does not offer them.
{% endhint %}
{% endtab %}

{% tab title="🟣 .NET" %}
{% hint style="info" %}
Job schemas are published by Crystal workers only. .NET SDK workers do not write to Redis: they talk to a JoobQUI server's SDK gateway (`/api/v1/sdk`), and `client.RegisterWorkerAsync(...)` lists the worker and its queues on the **Workers** page. There is no schema publishing for .NET jobs yet, so the console's validated enqueue form does not offer them.
{% endhint %}
{% endtab %}
{% endtabs %}
{% endstep %}

{% step %}
### Publish Empty Queues and Schedules (`OperationsPublisher`)

Live workers register their active queues automatically, but empty queues (with no active workers yet) and YAML schedules should be published explicitly at worker startup so the console discovers them without scanning the Redis keyspace:

{% tabs %}
{% tab title="💎 Crystal" %}
{% code title="src/workers/publish_catalog.cr" lineNumbers="true" %}
```crystal
require "joobqui/operations_publisher"

schedules = JSON.parse(%([
  {
    "id": "invoice-rollup-daily",
    "name": "Daily Invoice Rollup",
    "expression": "0 2 * * *",
    "timezone": "UTC",
    "queue": "billing",
    "job_type": "SendInvoiceJob"
  }
]))

# Set schedule_controls: true ONLY if your worker scheduler honors JoobQUI::Schedules::State
JoobQUI::OperationsPublisher.publish(
  redis,
  queues: ["billing", "email", "default"],
  schedules: schedules,
  schedule_controls: true
)
```
{% endcode %}
{% endtab %}

{% tab title="🐍 Python" %}
{% hint style="info" %}
Queue and schedule catalogs are published by Crystal workers only. A Python worker's queues appear while it is registered with the SDK gateway (`client.register_worker(...)` (or `JoobQWorker.start()`), renewed at least every 30 seconds); empty queues and schedules of Python workers cannot be published yet.
{% endhint %}
{% endtab %}

{% tab title="🟦 TypeScript" %}
{% hint style="info" %}
Queue and schedule catalogs are published by Crystal workers only. A TypeScript worker's queues appear while it is registered with the SDK gateway (`client.registerWorker(...)` (or `JoobQWorker.start()`), renewed at least every 30 seconds); empty queues and schedules of TypeScript workers cannot be published yet.
{% endhint %}
{% endtab %}

{% tab title="💎 Ruby" %}
{% hint style="info" %}
Queue and schedule catalogs are published by Crystal workers only. A Ruby worker's queues appear while it is registered with the SDK gateway (`client.register_worker(...)`, renewed at least every 30 seconds); empty queues and schedules of Ruby workers cannot be published yet.
{% endhint %}
{% endtab %}

{% tab title="🐹 Go" %}
{% hint style="info" %}
Queue and schedule catalogs are published by Crystal workers only. A Go worker's queues appear while it is registered with the SDK gateway (`client.RegisterWorker(...)`, renewed at least every 30 seconds); empty queues and schedules of Go workers cannot be published yet.
{% endhint %}
{% endtab %}

{% tab title="🦀 Rust" %}
{% hint style="info" %}
Queue and schedule catalogs are published by Crystal workers only. A Rust worker's queues appear while it is registered with the SDK gateway (a `POST /api/v1/sdk/workers/register` request, renewed at least every 30 seconds); empty queues and schedules of Rust workers cannot be published yet.
{% endhint %}
{% endtab %}

{% tab title="☕ Java" %}
{% hint style="info" %}
Queue and schedule catalogs are published by Crystal workers only. A Java worker's queues appear while it is registered with the SDK gateway (`client.registerWorker(...)`, renewed at least every 30 seconds); empty queues and schedules of Java workers cannot be published yet.
{% endhint %}
{% endtab %}

{% tab title="🐘 PHP" %}
{% hint style="info" %}
Queue and schedule catalogs are published by Crystal workers only. A PHP worker's queues appear while it is registered with the SDK gateway (`$client->registerWorker(...)`, renewed at least every 30 seconds); empty queues and schedules of PHP workers cannot be published yet.
{% endhint %}
{% endtab %}

{% tab title="🟣 .NET" %}
{% hint style="info" %}
Queue and schedule catalogs are published by Crystal workers only. A .NET worker's queues appear while it is registered with the SDK gateway (`client.RegisterWorkerAsync(...)`, renewed at least every 30 seconds); empty queues and schedules of .NET workers cannot be published yet.
{% endhint %}
{% endtab %}
{% endtabs %}
{% endstep %}

{% step %}
### Publish Archived Workflow Metadata (Optional)

If your workers archive finished `joobq-pro` workflow runs to disk (`JoobQPro::Workflows::FileArchive`), publish a lightweight metadata record *after* each durable write so the SaaS **Workflow archive** page can list them:

{% tabs %}
{% tab title="💎 Crystal" %}
{% code title="src/workers/archive_hook.cr" lineNumbers="true" %}
```crystal
require "joobqui/operations_publisher"

# 1. After a durable archive write:
archived_run = archive.write(run_id, state, events)
JoobQUI::OperationsPublisher.publish_archived(redis, archived_run)

# 2. After deleting a run from your archive:
if archive.delete(run_id)
  JoobQUI::OperationsPublisher.remove_archived(redis, run_id)
end
```
{% endcode %}
{% endtab %}

{% tab title="🐍 Python" %}
{% hint style="info" %}
Archived workflow metadata is published by Crystal workers only: the Python SDK has no workflow archive, so there is nothing to publish.
{% endhint %}
{% endtab %}

{% tab title="🟦 TypeScript" %}
{% hint style="info" %}
Archived workflow metadata is published by Crystal workers only: the TypeScript SDK has no workflow archive, so there is nothing to publish.
{% endhint %}
{% endtab %}

{% tab title="💎 Ruby" %}
{% hint style="info" %}
Archived workflow metadata is published by Crystal workers only: the Ruby SDK has no workflow archive, so there is nothing to publish.
{% endhint %}
{% endtab %}

{% tab title="🐹 Go" %}
{% hint style="info" %}
Archived workflow metadata is published by Crystal workers only: the Go SDK has no workflow archive, so there is nothing to publish.
{% endhint %}
{% endtab %}

{% tab title="🦀 Rust" %}
{% hint style="info" %}
Archived workflow metadata is published by Crystal workers only: the Rust SDK has no workflow archive, so there is nothing to publish.
{% endhint %}
{% endtab %}

{% tab title="☕ Java" %}
{% hint style="info" %}
Archived workflow metadata is published by Crystal workers only: the Java SDK has no workflow archive, so there is nothing to publish.
{% endhint %}
{% endtab %}

{% tab title="🐘 PHP" %}
{% hint style="info" %}
Archived workflow metadata is published by Crystal workers only: the PHP SDK has no workflow archive, so there is nothing to publish.
{% endhint %}
{% endtab %}

{% tab title="🟣 .NET" %}
{% hint style="info" %}
Archived workflow metadata is published by Crystal workers only: the .NET SDK has no workflow archive, so there is nothing to publish.
{% endhint %}
{% endtab %}
{% endtabs %}
{% endstep %}
{% endstepper %}
{% endtab %}
{% endtabs %}

---

## Verify Your Connection

1. Sign in to the console at `/ui/` and select your organization and environment in the top header.
2. Visit **Overview** and **Workers** to confirm live worker heartbeats appear.
3. Visit **Queues** and **Schedules** to confirm your published queues and schedule definitions are visible.
