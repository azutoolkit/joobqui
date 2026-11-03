---
description: >-
  Day-2 production playbook for searching workflow runs by custom attributes,
  sending signals and validated updates, cancelling scopes, running bulk dry
  runs, and replaying archives.
icon: gears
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

# Signal, Cancel, Replay & Bulk-Manage Workflows

Running durable `joobq-pro` workflows in production means handling real-world edge cases: a customer asks to cancel just the gift-wrapping portion of an order, 150 runs are waiting on a partner webhook that missed a delivery, or you need to replay an archived workflow run against a newly deployed fix.

This guide shows you how to perform day-2 workflow operations from the console and the API.

{% hint style="info" %}
**Prerequisites**:
- **Role**: `operator` (or `admin` for registering search attributes and managing schedules/builds).
- **Environment**: Connected via `joobqui-agent` (Private Operations Service) or running Self-Hosted (`/api/v1`). Set `BASE_URL` to `https://your-saas.example.com/v1/environments/$ENV_ID/console/api/v1` (or `https://queues.example.com/api/v1`).
{% endhint %}

---

## 1. Search Workflows by Custom Search Attributes

Instead of hunting through thousands of run IDs, attach typed **Search Attributes** (`keyword`, `int`, `float`, `bool`, `time`) to your workflows so operators can filter runs by business identifiers like `customer`, `region`, or `total`.

{% tabs %}
{% tab title="1. Register Attribute (Admin / Env)" %}
Set `JOOBQUI_WORKFLOW_ATTRIBUTES="customer:keyword,total:int,vip:bool"` on startup, or register them via the API as an admin:

{% code title="Register Search Attribute" %}
```sh
curl -X POST "$BASE_URL/workflow-attributes" \
  -H "Authorization: Bearer $ADMIN_TOKEN" \
  -H "Content-Type: application/json" \
  -d '{"name": "customer", "type": "keyword"}'
```
{% endcode %}

{% hint style="warning" %}
Never store secrets in search attributes, and avoid naming an attribute `token`, `secret`, `password`, or `auth`—JoobQUI masks secret-looking names in every API response, which also prevents searching on them.
{% endhint %}
{% endtab %}

{% tab title="2. Query Runs by Match & Range" %}
{% code title="Search by eq and range" %}
```sh
# Find all running order-fulfilment workflows for customer "acme" with total >= 100
curl -G "$BASE_URL/workflows" \
  -H "Authorization: Bearer $TOKEN" \
  --data-urlencode "name=order-fulfilment" \
  --data-urlencode "status=running" \
  --data-urlencode "eq=customer:acme" \
  --data-urlencode "range=total:100.."
```
{% endcode %}
{% endtab %}
{% endtabs %}

---

## 2. Send a Signal vs. a Validated Update

`joobq-pro` gives you two ways to send data into a running workflow:

| Mechanism | Behavior | When to Use |
| :--- | :--- | :--- |
| **Signal** (`POST /workflows/:id/signal`) | Fire-and-forget event appended to the workflow history; unblocks `wait_for ..., signal: "name"`. | Human approvals, webhook callbacks, external notifications. |
| **Update** (`POST /workflows/:id/updates/:name`) | Validated synchronously against the workflow's registered validator and returns an outcome. | Changing an order's shipping address or line items only if the order hasn't shipped yet. |

{% tabs %}
{% tab title="📨 Send a Signal" %}
{% code title="POST /workflows/:id/signal" %}
```sh
curl -X POST "$BASE_URL/workflows/ord-42/signal" \
  -H "Authorization: Bearer $TOKEN" \
  -H "Content-Type: application/json" \
  -d '{
    "signal": "approve",
    "payload": {"approved_by": "ops@example.com"}
  }'
```
{% endcode %}
{% endtab %}

{% tab title="✅ Send a Validated Update" %}
{% code title="POST /workflows/:id/updates/:name" %}
```sh
curl -X POST "$BASE_URL/workflows/ord-42/updates/change_address" \
  -H "Authorization: Bearer $TOKEN" \
  -H "Content-Type: application/json" \
  -d '{
    "input": {"city": "Madrid", "postal_code": "28001"},
    "idempotency_key": "addr-change-ord-42-v1"
  }'
```
{% endcode %}
{% endtab %}
{% endtabs %}

---

## 3. Cancel vs. Terminate vs. Cancel a Single Scope

When you need to stop work in progress, choose the right level of surgical precision:

```mermaid
flowchart TD
    Stop["Need to stop a running workflow?"] --> Q1{"Only want to stop a sub-group of steps?"}
    Q1 -->|"Yes"| Scope["✂️ Cancel Scope<br/>POST /workflows/:id/scopes/:scope/cancel<br/>(Compensates just that scope; workflow continues)"]
    Q1 -->|"No, stop the whole run"| Q2{"Should completed steps undo their work (Saga)?"}
    Q2 -->|"Yes (Graceful)"| Cancel["🔄 Cancel Workflow<br/>POST /workflows/:id/cancel<br/>(Runs compensations newest-first, then closes Cancelled)"]
    Q2 -->|"No (Immediate kill)"| Terminate["🛑 Terminate Workflow<br/>POST /workflows/:id/terminate<br/>(Stops immediately; NO compensations run)"]
```

{% tabs %}
{% tab title="✂️ Cancel a Single Scope" %}
If your workflow defines a scope (e.g., `scope "gift_wrap"`), you can cancel and compensate *only* that scope while the rest of the order continues:

{% code title="POST /workflows/:id/scopes/:scope/cancel" %}
```sh
curl -X POST "$BASE_URL/workflows/ord-42/scopes/gift_wrap/cancel" \
  -H "Authorization: Bearer $TOKEN" \
  -H "Content-Type: application/json" \
  -d '{"reason": "Customer removed gift wrapping"}'
```
{% endcode %}
{% endtab %}

{% tab title="🔄 Cancel Workflow (With Compensation)" %}
{% code title="POST /workflows/:id/cancel" %}
```sh
curl -X POST "$BASE_URL/workflows/ord-42/cancel" \
  -H "Authorization: Bearer $TOKEN" \
  -H "Content-Type: application/json" \
  -d '{"reason": "Customer cancelled order"}'
```
{% endcode %}
{% endtab %}

{% tab title="🛑 Terminate Workflow (Immediate)" %}
{% code title="POST /workflows/:id/terminate" %}
```sh
curl -X POST "$BASE_URL/workflows/ord-42/terminate" \
  -H "Authorization: Bearer $TOKEN" \
  -H "Content-Type: application/json" \
  -d '{"reason": "Runaway loop in test run"}'
```
{% endcode %}
{% endtab %}
{% endtabs %}

---

## 4. Bulk Workflow Operations (with Dry Run!)

Need to signal, cancel, terminate, or re-drive up to **200 workflows at once**? Always run with `"dry_run": true` first to preview exactly which runs match your filter and which ones are eligible:

{% code title="Bulk Signal Preview (dry_run: true)" lineNumbers="true" %}
```sh
curl -X POST "$BASE_URL/workflows/bulk/signal" \
  -H "Authorization: Bearer $TOKEN" \
  -H "Content-Type: application/json" \
  -d '{
    "filter": {
      "name": "order-fulfilment",
      "status": "running",
      "eq": ["customer:acme"]
    },
    "signal": "approve",
    "payload": {"batch_approved": true},
    "dry_run": true
  }'
```
{% endcode %}

Once you've verified the matched run IDs in the response (or in the console's **Bulk Action Bar** preview), execute with `"dry_run": false`.

---

## 5. Replay an Archived Workflow Run

When `JOOBQUI_WORKFLOW_ARCHIVE_DIR` is configured with `JOOBQUI_WORKFLOW_ARCHIVE_REDACT=false`, retention writes finished runs as gzipped JSON files before pruning them from Redis. You can verify that your current workflow definition still replays an archived run deterministically:

{% code title="Replay Archived Run" %}
```sh
curl -X POST "$BASE_URL/workflow-archive/smoke-test-archived-sample/replay" \
  -H "Authorization: Bearer $TOKEN"
```
{% endcode %}

{% hint style="info" %}
By default, `JOOBQUI_WORKFLOW_ARCHIVE_REDACT` is `true`, which strips inputs, outputs, and secret-looking keys from archived files for privacy. A redacted archive can be browsed in **Workflow archive** (`/ui/workflow-archive`), but cannot be replayed (`409 archive_redacted`).
{% endhint %}
