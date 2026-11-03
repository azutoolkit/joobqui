---
description: >-
  Command-line syntax for joobqui, joobqui-selfhosted, joobqui-agent, and
  joobqui-worker, plus Crystal Worker SDK signatures for jobs, workflows, and
  publishers.
icon: terminal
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

# CLI Commands & Crystal Worker SDK

This reference covers the command-line interfaces for all JoobQUI binaries (`joobqui`, `joobqui-selfhosted`, `joobqui-agent`, `joobqui-worker`) and the Crystal APIs used inside customer workers.

---

## 1. Binaries Overview

| Binary | Entrypoint | Purpose |
| :--- | :--- | :--- |
| `bin/joobqui` | `src/control.cr` | SaaS Control Plane HTTP server and administrative CLI (`ControlPlane::CLI`). |
| `bin/joobqui-selfhosted` | `src/self_hosted.cr` | Licensed Self-Hosted console server (`/api/v1`) and account/invite CLI (`JoobQUI::Cli`). |
| `bin/joobqui-agent` | `src/operations_agent.cr` | Headless Private Operations Service beside customer workers (`Operations::Gate`). |
| `bin/joobqui-worker` | `src/queue_worker.cr` | Runs JoobQ queues and YAML schedules (`--worker`); serves no HTTP. |
| `bin/joobqui-demo-worker` | `src/demo_worker.cr` | Runs sample `joobq-pro` workflows (`smoke-test`, `order-fulfilment`, `ledger-close`). |

---

## 2. Command-Line Tasks Reference

{% tabs %}
{% tab title="☁️ SaaS Control Plane CLI (bin/joobqui)" %}
All commands (except `version` and `healthcheck`) require `DATABASE_URL`, `JOOBQUI_ENCRYPTION_KEYS`, and `JOOBQUI_METRICS_TOKEN` (or their `_FILE` equivalents).

{% code title="bin/joobqui Commands" lineNumbers="true" %}
```sh
# Start the SaaS Control Plane HTTP server (default when no argument is given)
bin/joobqui serve

# Run pending CQL control-plane database migrations
bin/joobqui migrate

# Verify configuration, PostgreSQL connectivity, and migration readiness (JSON output)
bin/joobqui doctor

# Print JoobQUI, Azu, and Crystal versions as JSON
bin/joobqui version

# Probe local HTTP health (/health/live on 127.0.0.1:$PORT)
bin/joobqui healthcheck

# Create the initial organization and admin user (reads JOOBQUI_BOOTSTRAP_PASSWORD[_FILE], 12..72 bytes)
bin/joobqui bootstrap <ORG_SLUG> <ORG_NAME> <ADMIN_EMAIL> <ADMIN_USERNAME>

# Register an environment for a Private Operations Service (joobqui-agent)
bin/joobqui register-service <ORGANIZATION_UUID> <ENV_SLUG> <ENV_NAME>

# Add or update an organization member's role (reads JOOBQUI_BOOTSTRAP_PASSWORD[_FILE] if creating account)
bin/joobqui member-add <ORGANIZATION_UUID> <EMAIL> <USERNAME> <viewer|operator|admin>

# Reset an account's password and revoke all its sessions and tokens (reads JOOBQUI_RESET_PASSWORD[_FILE])
bin/joobqui account-password <ACCOUNT_ID>

# Remove an account's MFA factors/recovery codes and revoke its credentials (requires Authly)
bin/joobqui account-mfa-reset <ACCOUNT_ID>

# Emergency: revoke ALL browser sessions, API tokens, and licensed tokens across all organizations
bin/joobqui sessions-revoke-all

# Manage OAuth clients (when Authly is enabled)
bin/joobqui client-create <NAME> <SCOPES> [<ORGANIZATION_UUID> <ACCOUNT_ID> [<ENVIRONMENT_UUID>]]
bin/joobqui client-rotate <CLIENT_UUID> [<ORGANIZATION_UUID>]
bin/joobqui client-revoke <CLIENT_UUID> [<ORGANIZATION_UUID>]
```
{% endcode %}
{% endtab %}

{% tab title="🏠 Self-Hosted CLI (bin/joobqui-selfhosted)" %}
Any first argument containing a colon (`task:name`) runs as a one-off CLI task instead of starting the HTTP server, applies pending migrations first, and writes an audit row with actor `cli:<os-user>`:

{% code title="bin/joobqui-selfhosted Commands" lineNumbers="true" %}
```sh
# Create an account (reads JOOBQUI_ACCOUNT_PASSWORD or prompts twice; first account is admin, later ones operator)
bin/joobqui-selfhosted accounts:create <EMAIL> <USERNAME> [--role viewer|operator|admin]

# Change an existing account's role and immediately end its active sessions
bin/joobqui-selfhosted accounts:role <EMAIL> <viewer|operator|admin>

# Permanently erase an account (deactivates, ends sessions, revokes tokens, rewrites PII to erased-<id>@invalid)
bin/joobqui-selfhosted accounts:erase <EMAIL> --yes

# Remove an account's TOTP 2FA, end its sessions, and revoke all API tokens it created
bin/joobqui-selfhosted accounts:mfa:reset <EMAIL>

# Generate a single-use sign-up invite code valid for DAYS (1..365, default 7)
bin/joobqui-selfhosted invites:create [DAYS] [--role viewer|operator|admin]
```
{% endcode %}

{% hint style="info" %}
Any unknown `task:name` argument prints the usage message and exits with status `1`—it never accidentally starts the HTTP server.
{% endhint %}
{% endtab %}
{% endtabs %}

---

## 3. Crystal Worker SDK Reference

{% tabs %}
{% tab title="📦 JoobQ::Job" %}
{% code title="Standard & Encrypted Job Definition" lineNumbers="true" %}
```crystal
struct InvoiceJob
  include JoobQ::Job

  @queue = "billing"
  @retries = 3
  @max_retries = 3
  @expires = 1.day.from_now.to_unix_ms

  # Standard JSON property
  property invoice_id : String = ""

  # AES-256-GCM field encrypted at rest (requires JOOBQUI_PAYLOAD_KEYS)
  encrypted_property customer_email : String = "", job_name: "InvoiceJob"

  def initialize
  end

  def initialize(@invoice_id : String, @customer_email : String)
  end

  def perform
    # Business logic here
  end
end

# Register for JoobQ queues and JoobQUI schedule runner:
JoobQ::QueueFactory.register_job_type(InvoiceJob)
JoobQUI::Schedules::JobTypes.register("InvoiceJob", InvoiceJob) do |job|
  JoobQ.store.enqueue(job)
end
```
{% endcode %}
{% endtab %}

{% tab title="🔀 JoobQPro::Workflows::DSL" %}
{% code title="Durable Workflow & Saga Blueprint" lineNumbers="true" %}
```crystal
module MyWorkflows
  extend JoobQPro::Workflows::DSL

  class ChargeActivity
    def perform(input : JSON::Any, ctx : JoobQPro::Workflows::ActivityContext) : JSON::Any
      JSON.parse({charged: true, attempt: ctx.attempt}.to_json)
    end
  end

  class RefundActivity
    def perform(input : JSON::Any, ctx : JoobQPro::Workflows::ActivityContext) : String
      "refunded"
    end
  end

  JoobQPro::Workflows.register_activity MyWorkflows::ChargeActivity
  JoobQPro::Workflows.register_activity MyWorkflows::RefundActivity

  def self.payment_flow : JoobQPro::Workflows::Blueprint
    workflow "payment-flow", timeout: 30.minutes do
      query "current_steps", ref("steps")

      step "charge", ChargeActivity,
        input: {order_id: input(:order_id)},
        retry: retry_policy(attempts: 3, initial: 2.seconds),
        compensate: compensation(RefundActivity)

      wait_for "confirm", signal: "confirmed", timeout: 15.minutes
      timer "settle", for: 5.seconds
    end
  end
end
```
{% endcode %}
{% endtab %}

{% tab title="📡 Direct-Redis Publishers" %}
#### `JoobQUI::ControlPlane::JobRegistryPublisher.publish`
Publishes a job's JSON Schema (up to 256 KiB, max depth 24) and indexes its queue in Redis (`joobqui:registry:v1:<JobName>` and `joobqui:queues:v1`):

{% code title="JobRegistryPublisher.publish" %}
```crystal
JoobQUI::ControlPlane::JobRegistryPublisher.publish(
  connection,              # Redis or Redis::PooledClient
  job_class : T.class,     # e.g., InvoiceJob
  queue : String,          # 1..100 chars matching /\A[A-Za-z0-9_.:-]{1,100}\z/
  retries : Int32 = 3,     # 0..1000
  ttl : Time::Span = 24.hours # > 0 and <= 7.days
) : Nil
```
{% endcode %}

#### `JoobQUI::OperationsPublisher.publish`
Publishes the configured queue list (max 100 queues) and schedule catalog (max 100 schedules, max 64 KiB total) to `joobqui:catalog:v1`:

{% code title="OperationsPublisher.publish" %}
```crystal
JoobQUI::OperationsPublisher.publish(
  connection,
  queues : Array(String),
  schedules : JSON::Any = JSON.parse("[]"),
  schedule_controls : Bool = false
) : Nil
```
{% endcode %}

#### `JoobQUI::OperationsPublisher.publish_archived` & `.remove_archived`
Maintains the newest 10,000 archived workflow run summaries in `joobqui:archive:v1` without exposing payloads or local file paths:

{% code title="OperationsPublisher.publish_archived" %}
```crystal
JoobQUI::OperationsPublisher.publish_archived(connection, run) : Nil
JoobQUI::OperationsPublisher.remove_archived(connection, id : String) : Nil
```
{% endcode %}
{% endtab %}
{% endtabs %}
