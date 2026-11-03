---
description: >-
  Quick reference for REST and WebSocket endpoints, standard error envelopes,
  HMAC-SHA-256 webhook signature verification, and Prometheus /metrics series.
icon: webhook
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

# HTTP API, WebSockets, Metrics & Webhooks

JoobQUI exposes a structured JSON and WebSocket API. You can fetch the live OpenAPI 3.1 document at `GET /api/v1/openapi.json` (or `GET /v1/openapi.json` on the SaaS Control Plane).

---

## 1. Base URLs & Authentication Headers

| Deployment Mode | Base Path | Authentication |
| :--- | :--- | :--- |
| **SaaS Operational Proxy** (`joobqui-agent`) | `/v1/environments/:env_id/console/api/v1` | Browser session cookie (+ `X-Requested-With: joobqui` on writes) or `Authorization: Bearer <token>` |
| **SaaS Direct-Redis Tenant API** | `/v1/environments/:env_id` | Browser session cookie (`X-JoobQUI-CSRF: 1` on writes) or `Authorization: Bearer <token>` |
| **Self-Hosted Console API** | `/api/v1` | Browser session cookie (+ `X-Requested-With: joobqui` on writes) or `Authorization: Bearer <token>` |

### Request & Response Conventions
- **Content-Type**: Every request with a body must send `Content-Type: application/json` (otherwise `415 unsupported_media_type`). Requests without a body need no `Content-Type`.
- **Correlation ID**: Every response echoes `X-Request-Id` and includes `request_id` in error payloads.
- **Standard Error Envelope**:
  {% code title="Error Response Envelope (JSON)" %}
  ```json
  {
    "error": {
      "code": "forbidden_role",
      "message": "Requires operator role",
      "details": null,
      "request_id": "0192e5c0-..."
    }
  }
  ```
  {% endcode %}

### Common Error Codes

| HTTP Status | Error Code | Meaning |
| :--- | :--- | :--- |
| `401` | `unauthorized` / `mfa_required` | Missing/expired session or token, or password succeeded and a second factor is required (`POST /session/mfa`). |
| `403` | `forbidden_role` | Authenticated caller lacks the required role (`viewer` < `operator` < `admin`). |
| `403` | `session_required` | Stored API token attempted an account/token/channel management call that requires a browser session. |
| `403` | `csrf_required` | Cookie-authenticated state change omitted `X-Requested-With: joobqui`. |
| `409` | `conflict` / `build_in_use` / `archive_redacted` | State conflict (e.g., DLQ CAS revision mismatch, retiring an active build, or replaying a redacted archive). |
| `415` | `unsupported_media_type` | Request body sent without `Content-Type: application/json`. |
| `422` | `invalid` / `invalid_payload` | Validation failure on request fields or job JSON Schema. |
| `429` | `rate_limited` | Throttle limit reached (inspect `Retry-After` response header). |
| `503` | `unavailable` / `secrets_key_required` | Redis, PostgreSQL, or critical audit intent write unavailable. |

---

## 2. Live WebSocket Stream (`GET /api/v1/stream`)

Connect to `/api/v1/stream` (or `/v1/environments/:env_id/console/api/v1/stream` on SaaS) with a valid session or `viewer` token to receive real-time events:
- **Job lifecycle events**: `enqueued`, `started`, `completed`, `failed`, `retrying`, `dead_lettered`.
- **Periodic telemetry snapshots**: queue depths, throughput, and p50/p95/p99 latency percentiles.
- **Session liveness**: The server re-checks session validity every `JOOBQUI_STREAM_PING_SECONDS` (25s default, 5s on SaaS/Licensed gates) and closes the socket immediately with policy code `1008` if the session or role was revoked.

---

## 3. Verifying Signed Alert Webhooks

When an alert fires and delivers to a **Webhook** notification channel, JoobQUI sends an `HTTPS POST` request (trying up to 3 times with 1s and 5s backoffs) carrying these headers:

| Header | Example | Description |
| :--- | :--- | :--- |
| `Content-Type` | `application/json` | Alert event JSON payload. |
| `X-JoobQUI-Delivery` | `0192e5d0-89ab-7000-...` | Unique delivery ID for idempotency. |
| `X-JoobQUI-Timestamp` | `1730658000` | Unix epoch timestamp (seconds) when signed. |
| `X-JoobQUI-Signature` | `sha256=6f4e...` | Present when a webhook secret is configured: `HMAC-SHA-256(secret, "<timestamp>.<raw_body>")`. |

{% tabs %}
{% tab title="💎 Crystal Verification" %}
{% code title="verify_webhook.cr" lineNumbers="true" %}
```crystal
require "openssl/hmac"
require "crypto/subtle"

def valid_joobqui_webhook?(raw_body : String, timestamp : String, signature_header : String, secret : String) : Bool
  # 1. Reject replays older than 5 minutes
  ts = timestamp.to_i64? || return false
  return false if (Time.utc.to_unix - ts).abs > 300

  # 2. Compute expected HMAC-SHA256 over "<timestamp>.<raw_body>"
  expected = "sha256=" + OpenSSL::HMAC.hexdigest(:sha256, secret, "#{timestamp}.#{raw_body}")
  Crypto::Subtle.constant_time_compare(expected, signature_header)
end
```
{% endcode %}
{% endtab %}

{% tab title="🟦 Node.js / TypeScript Verification" %}
{% code title="verifyWebhook.ts" lineNumbers="true" %}
```ts
import crypto from "node:crypto";

export function verifyJoobquiWebhook(
  rawBody: string,
  timestamp: string,
  signatureHeader: string,
  secret: string
): boolean {
  const ts = Number(timestamp);
  if (!Number.isFinite(ts) || Math.abs(Date.now() / 1000 - ts) > 300) {
    return false;
  }
  const expected =
    "sha256=" +
    crypto
      .createHmac("sha256", secret)
      .update(`${timestamp}.${rawBody}`)
      .digest("hex");

  const a = Buffer.from(expected);
  const b = Buffer.from(signatureHeader);
  return a.length === b.length && crypto.timingSafeEqual(a, b);
}
```
{% endcode %}
{% endtab %}
{% endtabs %}

---

## 4. Prometheus Metrics (`GET /metrics`)

`GET /metrics` returns Prometheus text exposition format.
- On **Self-Hosted / Agent**: Requires a `viewer` bearer token (or session).
- On **SaaS Control Plane**: Requires `Authorization: Bearer <JOOBQUI_METRICS_TOKEN>`.

{% code title="prometheus.yml" lineNumbers="true" %}
```yaml
scrape_configs:
  - job_name: joobqui
    metrics_path: /metrics
    scheme: https
    authorization:
      type: Bearer
      credentials: jq_your_viewer_token
    static_configs:
      - targets: ["queues.example.com"]
```
{% endcode %}

| Metric Series | Type | Labels | Description |
| :--- | :--- | :--- | :--- |
| `joobqui_queue_size` | Gauge | `queue` | Waiting jobs currently in the queue. |
| `joobqui_queue_processing` | Gauge | `queue` | Jobs currently being processed by workers. |
| `joobqui_queue_dead` | Gauge | `queue` | Dead-letter entries for the queue. |
| `joobqui_queue_paused` | Gauge | `queue` | `1` if the queue is paused, `0` if active. |
| `joobqui_queue_concurrency` | Gauge | `queue` | Configured worker concurrency for the queue. |
| `joobqui_jobs_processed_total` | Counter | `queue` | Cumulative jobs processed. |
| `joobqui_job_duration_seconds` | Summary / Histogram | `queue` | Job execution duration in seconds. |
| `joobqui_workers_registered` | Gauge | — | Number of live registered worker processes. |
| `joobqui_workflows` | Gauge | `status` | Workflow runs by status (`running`, `completed`, `failed`, `cancelled`, `timed_out`, `terminated`). |
| `joobqui_workflow_pruned_total` | Counter | — | Finished workflows deleted by retention. |
| `joobqui_workflow_archived_total` | Counter | — | Finished workflows written to `JOOBQUI_WORKFLOW_ARCHIVE_DIR`. |
| `joobqui_workflow_archive_failures` | Gauge | — | Runs still in Redis that failed to archive on the last retention pass. |
| `joobqui_workflow_retention_skipped_total` | Counter | — | Retention passes skipped because an archive-enabled deployment ran on an instance without `JOOBQUI_WORKFLOW_ARCHIVE_DIR`. |
| `joobqui_leader` | Gauge | `role` | `1` if this instance holds the leader lease (`alerts` or `retention`), `0` otherwise. |
| `joobqui_api_requests_total` | Counter | `method`, `status_class` | Per-instance HTTP API request counter (`2xx`, `4xx`, `5xx`). |
| `joobqui_api_request_duration_seconds` | Histogram | `method` | Per-instance HTTP API latency. |
| `joobqui_metrics_truncated` | Gauge | — | `1` if the deployment has more than 200 queues (scrape output is capped at 200 queues). |
| `joobqui_build_info` | Gauge | `version`, `crystal` | Constant `1` with build metadata labels. |
| `joobqui_process_start_time_seconds` | Gauge | — | Unix epoch timestamp when the process started. |
