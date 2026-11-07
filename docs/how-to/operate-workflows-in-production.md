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

*How-to · Pro · JoobQUI*

Find workflow runs, signal or update them, stop them, act on many at once, and replay archived runs, from the console or `/api/v1`.

{% hint style="info" %}
**Prerequisites**:
- **Role**: `operator` (or `admin` for registering search attributes and managing schedules/builds).
- **Environment**: a self-hosted JoobQUI with a JoobQ Pro key: without one the `/api/v1/workflows*` and `/api/v1/workflow-*` routes are not served. Set `BASE_URL` to `https://queues.example.com/api/v1`.
- **Crystal or SDK**: updates and cancellation scopes are declared in Crystal workflows only at this release; signals, queries, bulk operations and archive replay work for runs from any language.
{% endhint %}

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

Send a signal to unblock a `wait_for` step, or an update when the workflow must validate the change and answer:

{% tabs %}
{% tab title="📨 Send a Signal" %}
{% code title="POST /workflows/:id/signal" %}
```sh
curl -X POST "$BASE_URL/workflows/ord-42/signal" \
  -H "Authorization: Bearer $TOKEN" \
  -H "Content-Type: application/json" \
  -d '{
    "name": "approve",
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
    "update_id": "addr-change-ord-42-v1"
  }'
```
{% endcode %}
{% endtab %}
{% endtabs %}

---

## 3. Cancel vs. Terminate vs. Cancel a Single Scope

Cancel runs compensations, newest first, before the run ends; terminate ends it at once and runs none; cancelling a scope unwinds only that scope ([Workflows and sagas](https://joobq-website.onrender.com/docs/explanation/durable-workflows)):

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

To signal, cancel, terminate or re-drive many runs, call `POST /workflows/bulk` with an `action`. Select the runs by `ids` (at most 200), or with `"all_matching": true`, a `limit` of 1 to 500 and at least one of `status`, `name` or `search`. Run it with `"dry_run": true` first to see which runs it selects:

{% code title="Bulk Signal Preview (dry_run: true)" lineNumbers="true" %}
```sh
curl -X POST "$BASE_URL/workflows/bulk" \
  -H "Authorization: Bearer $TOKEN" \
  -H "Content-Type: application/json" \
  -d '{
    "action": "signal",
    "all_matching": true,
    "name": "order-fulfilment",
    "status": "running",
    "limit": 200,
    "signal": "approve",
    "payload": {"batch_approved": true},
    "dry_run": true
  }'
```
{% endcode %}

Check the `ids` in the answer, then send the same call with `"dry_run": false`.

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
