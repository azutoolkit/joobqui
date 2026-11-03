---
description: >-
  Handle a downstream incident cleanly: pause the affected queue, inspect masked
  payloads, export CSV/JSON snapshots, and safely re-drive single or bulk dead
  letters.
icon: skull-crossbones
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

# Triage, Redrive & Export Dead Letters

When a background job fails repeatedly and exhausts its `@max_retries`, JoobQ moves it into the **Dead Letter Queue (`joobq:dead_letter`)**. This keeps broken payloads or downstream outages from blocking healthy work—while preserving the failed job so you can inspect, export, or re-run it once the underlying issue is fixed.

This guide shows you how to handle a dead-letter incident step by step, both in the Console UI and via the HTTP API.

```mermaid
flowchart TD
    Incident["🚨 Dead Letters Spiking!"] --> Step1["1. Pause the Affected Queue<br/>(Stop creating more dead letters)"]
    Step1 --> Step2["2. Inspect Error & Masked Payload<br/>(Identify root cause)"]
    Step2 --> Step3{"What caused the failure?"}
    Step3 -->|"Downstream outage<br/>(Now recovered)"| Redrive["3a. Redrive Single or Bulk Jobs<br/>(Resets retries & re-enqueues)"]
    Step3 -->|"Poison / invalid payload<br/>(Should never run)"| Purge["3b. Purge Bad Dead Letters<br/>(Export CSV/JSON first!)"]
    Redrive --> Step4["4. Resume the Queue & Monitor"]
    Purge --> Step4
```

{% hint style="info" %}
**Prerequisites**:
- At least the **`operator`** role in the target environment (`viewer` can inspect and export dead letters, but cannot pause queues, redrive, or purge).
- For API commands, set `BASE_URL` to `https://your-saas.example.com/v1/environments/$ENV_ID/console/api/v1` (SaaS + Agent) or `https://queues.example.com/api/v1` (Self-Hosted), and `TOKEN` to an operator or admin bearer token.
{% endhint %}

---

## Incident Response Playbook

{% stepper %}
{% step %}
### Pause the Affected Queue

If an external dependency (like an email relay or payment gateway) is down, pause the queue first so waiting jobs stay safe in Redis instead of failing into the DLQ:

{% tabs %}
{% tab title="🖥️ Console UI" %}
1. Open **Queues** (`/ui/queues`).
2. Find the affected queue (e.g., `email`) and click **Pause**.
{% endtab %}

{% tab title="🌐 HTTP API (cURL)" %}
{% code title="Pause Queue" %}
```sh
curl -X POST "$BASE_URL/queues/email/pause" \
  -H "Authorization: Bearer $TOKEN"
```
{% endcode %}
{% endtab %}
{% endtabs %}
{% endstep %}

{% step %}
### Inspect and Filter Dead Letters

{% tabs %}
{% tab title="🖥️ Console UI" %}
1. Open **Dead Letters** (`/ui/dlq`).
2. Filter by queue name or browse the list. Click any entry to view its `jid`, `job_class`, `error`, timestamp, and redacted JSON payload.
{% endtab %}

{% tab title="🌐 HTTP API (cURL)" %}
{% code title="List Dead Letters" %}
```sh
curl -s "$BASE_URL/dlq?queue=email&limit=25" \
  -H "Authorization: Bearer $TOKEN"
```
{% endcode %}
{% endtab %}
{% endtabs %}
{% endstep %}

{% step %}
### Export Dead Letters Before Bulk Changes

Before purging or bulk re-driving thousands of entries, grab a snapshot for your incident post-mortem:

{% tabs %}
{% tab title="🖥️ Console UI" %}
Click **Export JSON** or **Export CSV** in the top-right corner of the **Dead Letters** page.
{% endtab %}

{% tab title="🌐 HTTP API (cURL)" %}
{% code title="Export JSON & CSV" %}
```sh
# Export up to 10,000 dead letters as JSON (with masked payloads)
curl -s "$BASE_URL/exports/dlq?format=json&queue=email&limit=1000" \
  -H "Authorization: Bearer $TOKEN" \
  -o dlq-email-incident.json

# Or export as CSV (metadata only; payloads are omitted from CSV exports by design)
curl -s "$BASE_URL/exports/dlq?format=csv&queue=email&limit=1000" \
  -H "Authorization: Bearer $TOKEN" \
  -o dlq-email-incident.csv
```
{% endcode %}
{% endtab %}
{% endtabs %}
{% endstep %}

{% step %}
### Redrive Dead Letters Back to Their Queue

Once your downstream service is healthy (or you've deployed a bug fix to your workers), send the failed jobs back to their original queue. Re-driving resets the job's retry count and clears the recorded error.

{% tabs %}
{% tab title="🖥️ Console UI" %}
Tick the checkboxes next to the dead letters you want to recover and click **Re-drive** in the Bulk Action Bar.
{% endtab %}

{% tab title="🛡️ Operations Service / Self-Hosted API" %}
{% code title="Single & Bulk Redrive" %}
```sh
# Redrive a single dead letter by JID
curl -X POST "$BASE_URL/dlq/0192e5b0-1234-7000-8000-abcdef123456/redrive" \
  -H "Authorization: Bearer $TOKEN"

# Bulk redrive multiple JIDs at once (reports per-job outcome)
curl -X POST "$BASE_URL/dlq/redrive" \
  -H "Authorization: Bearer $TOKEN" \
  -H "Content-Type: application/json" \
  -d '{
    "jids": [
      "0192e5b0-1234-7000-8000-abcdef123456",
      "0192e5b0-5678-7000-8000-abcdef654321"
    ]
  }'
```
{% endcode %}
{% endtab %}

{% tab title="⚡ Direct-Redis Tenant API (CAS)" %}
When using the Direct-Redis SaaS API (`/v1/environments/:id/dlq/redrive`), supply an `Idempotency-Key` header along with the item's observed `position` and `revision` (SHA-1) so concurrent operators never accidentally redrive a shifted item:

{% code title="Compare-and-Set Redrive" %}
```sh
curl -X POST "https://your-saas.example.com/v1/environments/$ENV_ID/dlq/redrive" \
  -H "Authorization: Bearer $TOKEN" \
  -H "Idempotency-Key: redrive-incident-2026-11-03-01" \
  -H "Content-Type: application/json" \
  -d '{
    "position": 0,
    "revision": "a94a8fe5ccb19ba61c4c0873d391e987982fbbd3"
  }'
```
{% endcode %}

{% hint style="warning" %}
If another operator or worker modified the DLQ list before your request arrived, the server returns `409 Conflict` without touching Redis. Refresh the list and retry with the updated position and revision.
{% endhint %}
{% endtab %}
{% endtabs %}
{% endstep %}

{% step %}
### Purge Poison Jobs (If Needed) & Resume Queue

If a batch of dead letters was caused by malformed test data that should never be executed, delete them permanently, then resume the queue:

{% code title="Delete & Resume" %}
```sh
# Bulk delete selected JIDs
curl -X POST "$BASE_URL/dlq/delete" \
  -H "Authorization: Bearer $TOKEN" \
  -H "Content-Type: application/json" \
  -d '{
    "jids": ["0192e5b0-bad0-7000-8000-000000000001"]
  }'

# Resume the queue
curl -X POST "$BASE_URL/queues/email/resume" \
  -H "Authorization: Bearer $TOKEN"
```
{% endcode %}
{% endstep %}
{% endstepper %}
