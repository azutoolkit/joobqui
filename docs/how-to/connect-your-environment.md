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
    Browser["👩‍💻 Operator Browser<br/>(/ui/ Single Console)"] --> SaaS["☁️ JoobQUI SaaS Control Plane<br/>(Identity, RBAC, Central Audit)"]

    subgraph OptionA["Option A: Private Operations Service (Full Controls)"]
        direction LR
        Agent["🛡️ joobqui-agent<br/>(Verifies 30s signed grants)"]
        RedisA[("Redis<br/>(Queues & Workflows)")]
        ArchiveA[("Workflow Archive<br/>(Local Volume)")]
        Agent --> RedisA
        Agent --> ArchiveA
    end

    subgraph OptionB["Option B: Direct Redis + Worker Publishers (Lightweight)"]
        direction LR
        RedisB[("TLS / ACL Redis<br/>(Bounded Lua reads & controls)")]
        WorkerB["⚙️ Customer Worker<br/>(Publishes schemas & catalogs)"]
        WorkerB -.->|"JobRegistryPublisher<br/>OperationsPublisher"| RedisB
    end

    SaaS -->|"1. Signed HTTPS Proxy<br/>(/v1/environments/:id/console/api/v1)"| Agent
    SaaS -->|"2. Direct TLS + ACL<br/>(/v1/environments/:id/...)"| RedisB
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

{% stepper %}
{% step %}
### Publish Job Schemas (`JobRegistryPublisher`)

Because the SaaS control plane never loads your Crystal code, your worker publishes a JSON Schema for each job class it wants operators or API callers to enqueue:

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
{% endstep %}

{% step %}
### Publish Empty Queues and Schedules (`OperationsPublisher`)

Live workers register their active queues automatically, but empty queues (with no active workers yet) and YAML schedules should be published explicitly at worker startup so the console discovers them without scanning the Redis keyspace:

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
{% endstep %}

{% step %}
### Publish Archived Workflow Metadata (Optional)

If your workers archive finished `joobq-pro` workflow runs to disk (`JoobQPro::Workflows::FileArchive`), publish a lightweight metadata record *after* each durable write so the SaaS **Workflow archive** page can list them:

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
{% endstep %}
{% endstepper %}
{% endtab %}
{% endtabs %}

---

## Verify Your Connection

1. Sign in to the console at `/ui/` and select your organization and environment in the top header.
2. Visit **Overview** and **Workers** to confirm live worker heartbeats appear.
3. Visit **Queues** and **Schedules** to confirm your published queues and schedule definitions are visible.
