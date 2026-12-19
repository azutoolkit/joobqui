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

JoobQUI exposes a structured JSON and WebSocket API. The routes below are generated from the OpenAPI 3.1 document a self-hosted server serves at `GET /api/v1/openapi.json` (and `GET /api/v1/sdk/openapi.json` for the SDK gateway).

*Reference · JoobQUI*

---

## 1. Base URLs & Authentication Headers

Base path: `/api/v1`. Authenticate with the browser session cookie (state-changing calls also need `X-Requested-With: joobqui`) or `Authorization: Bearer <token>` (an API token from **Access** or `JOOBQUI_API_TOKENS`). The SDK gateway (`/api/v1/sdk/*`) takes only `Authorization: Bearer $JOOBQUI_SDK_TOKEN`.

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
| `401` | `unauthenticated` / `mfa_required` | No valid session or token, or the password was right and a second factor is required (`POST /session/mfa`). |
| `403` | `forbidden_role` | The caller's role is below the route's (`viewer` < `operator` < `admin`). |
| `403` | `mfa_enrolment_required` | The account must enrol a second factor first. |
| `403` | `session_required` | A stored API token tried to manage tokens, users or channels; that needs a console session. |
| `403` | `csrf` | A cookie-authenticated change came without `X-Requested-With: joobqui`. |
| `409` | `conflict` / `build_in_use` / `archive_redacted` | A state conflict. |
| `413` | `payload_too_large` | The body is over the limit. |
| `415` | `unsupported_media_type` | A body was sent without `Content-Type: application/json`. |
| `422` | `invalid_request` | A field failed validation; `details` says which. |
| `429` | `rate_limited` | Too many attempts; see `Retry-After`. |
| `503` | `unavailable` / `secrets_key_required` | Redis, PostgreSQL or a critical audit write is unavailable, or `JOOBQUI_SECRETS_KEY` is needed. |

---

## 2. Live WebSocket Stream (`GET /api/v1/stream`)

Connect with a session or a `viewer` token. Each message is an envelope `{v, id, ts, type, data}`; `type` is a lifecycle event such as `job.enqueued`, `job.started`, `job.completed`, `job.retrying`, `job.dead`, `queue.paused` or `queue.resized`. Every `JOOBQUI_STREAM_PING_SECONDS` (default 25) the server re-checks the session and closes the socket with code `1008` (policy violation, "session ended") when it has ended.

---

## 3. Verifying Signed Alert Webhooks

When an alert fires and delivers to a **Webhook** notification channel, JoobQUI sends an `HTTPS POST` request (trying up to 3 times with 1s and 5s backoffs) carrying these headers:

| Header | Example | Description |
| :--- | :--- | :--- |
| `Content-Type` | `application/json` | Alert event JSON payload. |
| `X-JoobQUI-Delivery` | `fired:0192e5d0-89ab-7000-...` | `<event>:<alert id>`, the same on every retry of that event. |
| `X-JoobQUI-Timestamp` | `1730658000` | Unix epoch timestamp (seconds) when signed. |
| `X-JoobQUI-Signature` | `sha256=6f4e...` | Present when a webhook secret is configured: `HMAC-SHA-256(secret, "<timestamp>.<raw_body>")`. |

Verify the signature over the raw request body, before you parse it. Each tab uses only the language's standard library (Rust: the `hmac`, `sha2` and `hex` crates):

{% tabs %}
{% tab title="💎 Crystal" %}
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

{% tab title="🐍 Python" %}
{% code title="verify_webhook.py" lineNumbers="true" %}
```python
import hashlib
import hmac
import time


def valid_joobqui_webhook(raw_body: bytes, timestamp: str, signature_header: str, secret: str) -> bool:
    # 1. Reject replays older than 5 minutes
    try:
        ts = int(timestamp)
    except ValueError:
        return False
    if abs(time.time() - ts) > 300:
        return False

    # 2. Compute expected HMAC-SHA256 over "<timestamp>.<raw_body>"
    mac = hmac.new(secret.encode(), timestamp.encode() + b"." + raw_body, hashlib.sha256)
    return hmac.compare_digest("sha256=" + mac.hexdigest(), signature_header)
```
{% endcode %}
{% endtab %}

{% tab title="🟦 TypeScript" %}
{% code title="verifyWebhook.ts" lineNumbers="true" %}
```typescript
import crypto from 'node:crypto'

export function verifyJoobquiWebhook(rawBody: string, timestamp: string, signatureHeader: string, secret: string): boolean {
  // 1. Reject replays older than 5 minutes
  const ts = Number(timestamp)
  if (!Number.isFinite(ts) || Math.abs(Date.now() / 1000 - ts) > 300) {
    return false
  }

  // 2. Compute expected HMAC-SHA256 over "<timestamp>.<raw_body>"
  const expected = 'sha256=' + crypto.createHmac('sha256', secret).update(`${timestamp}.${rawBody}`).digest('hex')
  const a = Buffer.from(expected)
  const b = Buffer.from(signatureHeader)
  return a.length === b.length && crypto.timingSafeEqual(a, b)
}
```
{% endcode %}
{% endtab %}

{% tab title="💎 Ruby" %}
{% code title="verify_webhook.rb" lineNumbers="true" %}
```ruby
require "openssl"

def valid_joobqui_webhook?(raw_body, timestamp, signature_header, secret)
  # 1. Reject replays older than 5 minutes
  ts = Integer(timestamp, exception: false) or return false
  return false if (Time.now.to_i - ts).abs > 300

  # 2. Compute expected HMAC-SHA256 over "<timestamp>.<raw_body>"
  expected = "sha256=" + OpenSSL::HMAC.hexdigest("SHA256", secret, "#{timestamp}.#{raw_body}")
  OpenSSL.secure_compare(expected, signature_header)
end
```
{% endcode %}
{% endtab %}

{% tab title="🐹 Go" %}
{% code title="verify_webhook.go" lineNumbers="true" %}
```go
package main

import (
	"crypto/hmac"
	"crypto/sha256"
	"encoding/hex"
	"strconv"
	"time"
)

func ValidJoobquiWebhook(rawBody []byte, timestamp, signatureHeader, secret string) bool {
	// 1. Reject replays older than 5 minutes
	ts, err := strconv.ParseInt(timestamp, 10, 64)
	if err != nil {
		return false
	}
	if age := time.Now().Unix() - ts; age > 300 || age < -300 {
		return false
	}

	// 2. Compute expected HMAC-SHA256 over "<timestamp>.<raw_body>"
	mac := hmac.New(sha256.New, []byte(secret))
	mac.Write([]byte(timestamp + "."))
	mac.Write(rawBody)
	expected := "sha256=" + hex.EncodeToString(mac.Sum(nil))
	return hmac.Equal([]byte(expected), []byte(signatureHeader))
}
```
{% endcode %}
{% endtab %}

{% tab title="🦀 Rust" %}
{% code title="src/verify_webhook.rs" lineNumbers="true" %}
```rust
// Cargo.toml: hmac = "0.12", sha2 = "0.10", hex = "0.4"
use hmac::{Hmac, Mac};
use sha2::Sha256;
use std::time::{SystemTime, UNIX_EPOCH};

pub fn valid_joobqui_webhook(raw_body: &[u8], timestamp: &str, signature_header: &str, secret: &str) -> bool {
    // 1. Reject replays older than 5 minutes
    let Ok(ts) = timestamp.parse::<i64>() else { return false };
    let now = SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_secs() as i64).unwrap_or(0);
    if (now - ts).abs() > 300 {
        return false;
    }

    // 2. Check HMAC-SHA256 over "<timestamp>.<raw_body>" (verify_slice compares in constant time)
    let Some(hex_sig) = signature_header.strip_prefix("sha256=") else { return false };
    let Ok(signature) = hex::decode(hex_sig) else { return false };
    let Ok(mut mac) = Hmac::<Sha256>::new_from_slice(secret.as_bytes()) else { return false };
    mac.update(timestamp.as_bytes());
    mac.update(b".");
    mac.update(raw_body);
    mac.verify_slice(&signature).is_ok()
}
```
{% endcode %}
{% endtab %}

{% tab title="☕ Java" %}
{% code title="src/main/java/com/acme/WebhookVerifier.java" lineNumbers="true" %}
```java
package com.acme;

import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.util.HexFormat;
import javax.crypto.Mac;
import javax.crypto.spec.SecretKeySpec;

public final class WebhookVerifier {
    public static boolean validJoobquiWebhook(String rawBody, String timestamp, String signatureHeader, String secret)
            throws Exception {
        // 1. Reject replays older than 5 minutes
        long ts;
        try {
            ts = Long.parseLong(timestamp);
        } catch (NumberFormatException e) {
            return false;
        }
        if (Math.abs(System.currentTimeMillis() / 1000 - ts) > 300) {
            return false;
        }

        // 2. Compute expected HMAC-SHA256 over "<timestamp>.<raw_body>"
        Mac mac = Mac.getInstance("HmacSHA256");
        mac.init(new SecretKeySpec(secret.getBytes(StandardCharsets.UTF_8), "HmacSHA256"));
        byte[] digest = mac.doFinal((timestamp + "." + rawBody).getBytes(StandardCharsets.UTF_8));
        String expected = "sha256=" + HexFormat.of().formatHex(digest);
        return MessageDigest.isEqual(
            expected.getBytes(StandardCharsets.UTF_8), signatureHeader.getBytes(StandardCharsets.UTF_8));
    }

    private WebhookVerifier() {}
}
```
{% endcode %}
{% endtab %}

{% tab title="🐘 PHP" %}
{% code title="verify_webhook.php" lineNumbers="true" %}
```php
<?php

declare(strict_types=1);

function valid_joobqui_webhook(string $rawBody, string $timestamp, string $signatureHeader, string $secret): bool
{
    // 1. Reject replays older than 5 minutes
    if (!ctype_digit($timestamp) || abs(time() - (int) $timestamp) > 300) {
        return false;
    }

    // 2. Compute expected HMAC-SHA256 over "<timestamp>.<raw_body>"
    $expected = 'sha256=' . hash_hmac('sha256', "{$timestamp}.{$rawBody}", $secret);
    return hash_equals($expected, $signatureHeader);
}
```
{% endcode %}
{% endtab %}

{% tab title="🟣 .NET" %}
{% code title="WebhookVerifier.cs" lineNumbers="true" %}
```csharp
using System;
using System.Security.Cryptography;
using System.Text;

public static class WebhookVerifier
{
    public static bool ValidJoobquiWebhook(string rawBody, string timestamp, string signatureHeader, string secret)
    {
        // 1. Reject replays older than 5 minutes
        if (!long.TryParse(timestamp, out var ts) || Math.Abs(DateTimeOffset.UtcNow.ToUnixTimeSeconds() - ts) > 300)
            return false;

        // 2. Compute expected HMAC-SHA256 over "<timestamp>.<raw_body>"
        var digest = HMACSHA256.HashData(Encoding.UTF8.GetBytes(secret), Encoding.UTF8.GetBytes($"{timestamp}.{rawBody}"));
        var expected = "sha256=" + Convert.ToHexString(digest).ToLowerInvariant();
        return CryptographicOperations.FixedTimeEquals(Encoding.UTF8.GetBytes(expected), Encoding.UTF8.GetBytes(signatureHeader));
    }
}
```
{% endcode %}
{% endtab %}
{% endtabs %}

---

## 4. Prometheus Metrics (`GET /metrics`)

`GET /metrics` returns Prometheus text exposition format.
Requires a `viewer` (or higher) bearer token or session; anything else gets `401`.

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
| `joobqui_job_duration_seconds` | Histogram | `queue` | Job execution duration in seconds. |
| `joobqui_workers_registered` | Gauge | — | Number of live registered worker processes. |
| `joobqui_workflows` | Gauge | `status` | Workflow runs by status (`running`, `completed`, `failed`, `cancelled`, `timed_out`, `terminated`). |
| `joobqui_workflow_pruned_total` | Counter | — | Finished workflows deleted by retention. |
| `joobqui_workflow_archived_total` | Counter | — | Finished workflows written to `JOOBQUI_WORKFLOW_ARCHIVE_DIR`. |
| `joobqui_workflow_archive_failures` | Gauge | — | Runs still in Redis that failed to archive on the last retention pass. |
| `joobqui_workflow_retention_skipped_total` | Counter | — | Retention passes skipped because an archive-enabled deployment ran on an instance without `JOOBQUI_WORKFLOW_ARCHIVE_DIR`. |
| `joobqui_leader` | Gauge | `role` | `1` if this instance holds the leader lease (`alerts` or `retention`), `0` otherwise. |
| `joobqui_api_requests_total` | Counter | `method`, `route`, `status_class` | Per-instance HTTP API request counter (`2xx`, `4xx`, `5xx`). |
| `joobqui_api_request_duration_seconds` | Histogram | `method`, `route`, `status_class` | Per-instance HTTP API latency. |
| `joobqui_metrics_truncated` | Gauge | — | `1` if the deployment has more than 200 queues (scrape output is capped at 200 queues). |
| `joobqui_build_info` | Gauge | `version`, `<component>_version`, `crystal_version` | Constant `1` with build metadata labels. |
| `joobqui_process_start_time_seconds` | Gauge | — | Unix epoch timestamp when the process started. |

---

## 5. `/api/v1` routes

Role is the `x-required-role` of the route; `public` routes need no credentials.

| Method | Path | Role | Summary |
| :--- | :--- | :--- | :--- |
| `POST` | `/api/v1/accounts` | public | Sign up for an account, where sign-up is open or by invite |
| `GET` | `/api/v1/alerts` | viewer | Alert overview: active alerts, rules and recent history |
| `GET` | `/api/v1/alerts/active` | viewer | List the alerts firing now |
| `GET` | `/api/v1/alerts/history` | viewer | Page through past alerts |
| `GET` | `/api/v1/alerts/options` | viewer | What alert rules can watch and notify |
| `GET` | `/api/v1/alerts/rules` | viewer | List the alert rules |
| `POST` | `/api/v1/alerts/rules` | operator | Create an alert rule |
| `DELETE` | `/api/v1/alerts/rules/{id}` | operator | Delete an alert rule |
| `PUT` | `/api/v1/alerts/rules/{id}` | operator | Enable or disable an alert rule |
| `POST` | `/api/v1/alerts/{id}/acknowledge` | operator | Acknowledge an alert |
| `GET` | `/api/v1/audit` | admin | Search the audit log, or download the selection |
| `GET` | `/api/v1/capabilities` | public | What this server can do and its limits |
| `GET` | `/api/v1/dlq` | viewer | Page through the dead letters, newest first |
| `POST` | `/api/v1/dlq/purge` | operator | Delete dead letters by jid, or all of them (optionally one queue's) |
| `POST` | `/api/v1/dlq/redrive` | operator | Re-drive dead letters back onto their queues |
| `POST` | `/api/v1/email/resend` | public | Send the verification email again |
| `POST` | `/api/v1/email/verify` | public | Confirm an email address with its token |
| `GET` | `/api/v1/export/dlq` | viewer | Download the dead letters as CSV or JSON |
| `GET` | `/api/v1/export/queues` | viewer | Download the queue list as CSV or JSON |
| `GET` | `/api/v1/jobs` | viewer | Page through jobs in one state, optionally of one queue |
| `POST` | `/api/v1/jobs/delete` | operator | Delete jobs in bulk |
| `POST` | `/api/v1/jobs/retry` | operator | Retry jobs in bulk (a dead job is re-driven, a delayed one runs now) |
| `DELETE` | `/api/v1/jobs/{jid}` | operator | Delete one job |
| `GET` | `/api/v1/jobs/{jid}` | viewer | Find a job by its jid |
| `POST` | `/api/v1/jobs/{jid}/retry` | operator | Retry one job |
| `GET` | `/api/v1/mfa` | viewer | Whether two-factor authentication is on for this account |
| `POST` | `/api/v1/mfa/disable` | viewer | Turn two-factor authentication off (needs the password and a code or recovery code) |
| `POST` | `/api/v1/mfa/enable` | viewer | Turn two-factor authentication on with a code from the app; answers the recovery codes, shown once |
| `POST` | `/api/v1/mfa/recovery-codes` | viewer | Replace the recovery codes (needs a valid code); answers the new ones, shown once |
| `POST` | `/api/v1/mfa/setup` | viewer | Start enrolling: a secret and an otpauth address for an authenticator app, shown once |
| `GET` | `/api/v1/notification-channels` | admin | List the notification channels |
| `POST` | `/api/v1/notification-channels` | admin | Create a notification channel |
| `DELETE` | `/api/v1/notification-channels/{id}` | admin | Delete a notification channel |
| `GET` | `/api/v1/notification-channels/{id}` | admin | Show one notification channel |
| `PUT` | `/api/v1/notification-channels/{id}` | admin | Change a notification channel |
| `POST` | `/api/v1/notification-channels/{id}/test` | admin | Send a test notification through a channel |
| `GET` | `/api/v1/openapi.json` | public | The OpenAPI 3.1 description of this API |
| `POST` | `/api/v1/password/forgot` | public | Ask for a password reset link by email |
| `POST` | `/api/v1/password/reset` | public | Set a new password with a reset token |
| `GET` | `/api/v1/queues` | viewer | List the queues with their sizes and workers |
| `POST` | `/api/v1/queues/{name}/clear` | operator | Delete every waiting job of a queue |
| `PUT` | `/api/v1/queues/{name}/concurrency` | operator | Ask the workers for a different concurrency on a queue |
| `GET` | `/api/v1/queues/{name}/jobs` | viewer | Page through a queue's waiting jobs |
| `POST` | `/api/v1/queues/{name}/pause` | operator | Pause a queue: workers stop taking its jobs |
| `POST` | `/api/v1/queues/{name}/resume` | operator | Resume a paused queue |
| `GET` | `/api/v1/schedules` | viewer | List the configured schedules |
| `GET` | `/api/v1/schedules/{id}` | viewer | Show one schedule |
| `POST` | `/api/v1/schedules/{id}/pause` | operator | Pause a schedule |
| `POST` | `/api/v1/schedules/{id}/resume` | operator | Resume a paused schedule |
| `POST` | `/api/v1/schedules/{id}/run` | operator | Enqueue one run of a schedule now |
| `POST` | `/api/v1/sdk/batches` | operator | Create a Pro batch of jobs with completion callbacks, filled and sealed in one call (Pro) |
| `GET` | `/api/v1/sdk/batches/{id}` | viewer | Read a Pro batch's progress: pending, succeeded and failed members (Pro) |
| `POST` | `/api/v1/sdk/blueprints` | operator | Register a workflow blueprint, versioned by its content hash |
| `POST` | `/api/v1/sdk/jobs` | operator | Enqueue a background job onto a queue |
| `POST` | `/api/v1/sdk/jobs/batch` | operator | Enqueue up to 500 background jobs in one call |
| `GET` | `/api/v1/sdk/openapi.json` | public | Describe the Polyglot SDK Gateway API as an OpenAPI 3.1 document |
| `POST` | `/api/v1/sdk/rate-limit` | operator | Reserve one slot of a sliding-window rate limit (Pro) |
| `POST` | `/api/v1/sdk/schedules` | operator | Register a code-declared cron/recurring job or workflow schedule, idempotent by name |
| `POST` | `/api/v1/sdk/tasks/ack` | operator | Settle up to 100 task leases in one call, each completed or failed |
| `POST` | `/api/v1/sdk/tasks/heartbeat` | operator | Extend every lease a worker holds in one call and check each for cancellation |
| `POST` | `/api/v1/sdk/tasks/poll` | operator | Claim due jobs and workflow steps from unpaused queues |
| `POST` | `/api/v1/sdk/tasks/{token}/complete` | operator | Commit task completion and output |
| `POST` | `/api/v1/sdk/tasks/{token}/fail` | operator | Record structured polyglot task failure and stack frames |
| `POST` | `/api/v1/sdk/tasks/{token}/heartbeat` | operator | Extend an active task lease and check for cancellation |
| `POST` | `/api/v1/sdk/workers/register` | operator | Register or heartbeat a polyglot SDK worker |
| `POST` | `/api/v1/sdk/workers/{id}/deregister` | operator | Deregister a polyglot SDK worker on shutdown |
| `POST` | `/api/v1/sdk/workflows` | operator | Start a durable workflow execution |
| `GET` | `/api/v1/sdk/workflows/{id}` | viewer | Describe one workflow run: status, output, failure and search attributes |
| `GET` | `/api/v1/sdk/workflows/{id}/history` | viewer | The events of a workflow run, after after_seq, at most limit |
| `POST` | `/api/v1/sdk/workflows/{id}/query` | operator | Ask a workflow run a read-only question |
| `GET` | `/api/v1/sdk/workflows/{id}/result` | viewer | The outcome of a workflow, following continue-as-new; waits up to wait_ms for it to close |
| `POST` | `/api/v1/sdk/workflows/{id}/search-attributes` | operator | Set and remove search attributes of a workflow's open run |
| `POST` | `/api/v1/sdk/workflows/{id}/signal` | operator | Deliver an asynchronous signal to a running workflow |
| `POST` | `/api/v1/sdk/workflows/{id}/updates` | operator | Send an update to a running workflow and wait for its outcome |
| `DELETE` | `/api/v1/session` | viewer | Sign out |
| `GET` | `/api/v1/session` | viewer | Who the caller is and their role |
| `POST` | `/api/v1/session` | public | Sign in with a username or email and a password |
| `POST` | `/api/v1/session/mfa` | public | Finish a sign-in with a one-time code or a recovery code |
| `GET` | `/api/v1/telemetry/summary` | viewer | Headline numbers, throughput and latency percentiles |
| `GET` | `/api/v1/tokens` | admin | List the API tokens (never the secrets) |
| `POST` | `/api/v1/tokens` | admin | Create an API token; the secret is shown once, in this answer |
| `DELETE` | `/api/v1/tokens/{id}` | admin | Revoke an API token |
| `GET` | `/api/v1/users` | admin | List the accounts |
| `PUT` | `/api/v1/users/{id}` | admin | Change an account's role or switch it on or off (one per call) |
| `POST` | `/api/v1/users/{id}/erase` | admin | Erase an account for good: tombstone its email and username, end its sessions, revoke its tokens |
| `GET` | `/api/v1/users/{id}/export` | admin | Export an account (without its hash) and the audit events that name it |
| `POST` | `/api/v1/users/{id}/mfa/reset` | admin | Reset another account's two-factor authentication and end its sessions |
| `GET` | `/api/v1/workers` | viewer | List the registered worker processes |
| `GET` | `/api/v1/workflow-archive` | viewer | Runs exported to the archive before retention deleted them, newest first |
| `GET` | `/api/v1/workflow-archive/{id}` | viewer | An archived run: its final state and a page of its events |
| `POST` | `/api/v1/workflow-archive/{id}/replay` | operator | Replay an archived run's history against the definition registered now |
| `GET` | `/api/v1/workflow-attributes` | viewer | The registered search attributes and their types |
| `POST` | `/api/v1/workflow-attributes` | admin | Register a search attribute name with its type |
| `GET` | `/api/v1/workflow-builds` | viewer | The worker build sets, what is pinned to each and whether workers are alive |
| `GET` | `/api/v1/workflow-builds/pinned` | viewer | How many open runs are pinned to each build set |
| `POST` | `/api/v1/workflow-builds/{build}/promote` | admin | Start new runs of a workflow on a build |
| `POST` | `/api/v1/workflow-builds/{build}/repin` | admin | Move the open runs pinned to a build set onto another build |
| `POST` | `/api/v1/workflow-builds/{build}/retire` | admin | Retire a build for good |
| `GET` | `/api/v1/workflow-definitions` | viewer | Search the workflow names that can be started |
| `GET` | `/api/v1/workflow-retention` | viewer | Whether finished workflows are pruned, and what the last pass removed |
| `GET` | `/api/v1/workflow-scheduler` | viewer | Whether anything is firing workflow schedules |
| `GET` | `/api/v1/workflow-schedules` | viewer | List the workflow schedules |
| `POST` | `/api/v1/workflow-schedules` | admin | Create a workflow schedule |
| `DELETE` | `/api/v1/workflow-schedules/{id}` | admin | Delete a workflow schedule (runs it started are left alone) |
| `GET` | `/api/v1/workflow-schedules/{id}` | viewer | Show one workflow schedule with its next runs |
| `PUT` | `/api/v1/workflow-schedules/{id}` | admin | Change a workflow schedule (fields left out keep their value) |
| `POST` | `/api/v1/workflow-schedules/{id}/backfill` | operator | Start the runs of the fire times in a past range |
| `POST` | `/api/v1/workflow-schedules/{id}/pause` | operator | Pause a workflow schedule |
| `POST` | `/api/v1/workflow-schedules/{id}/resume` | operator | Resume a paused workflow schedule from now |
| `POST` | `/api/v1/workflow-schedules/{id}/trigger` | operator | Start a run of the schedule now |
| `GET` | `/api/v1/workflows` | viewer | Page through workflow runs, newest first |
| `POST` | `/api/v1/workflows` | operator | Start a workflow run (a known id is a no-op) |
| `POST` | `/api/v1/workflows/bulk` | operator | Terminate, cancel, signal or re-drive many workflows at once |
| `GET` | `/api/v1/workflows/{id}` | viewer | Show one run with its steps |
| `POST` | `/api/v1/workflows/{id}/attributes` | operator | Set and remove search attributes of an open run |
| `POST` | `/api/v1/workflows/{id}/cancel` | operator | Cancel a running workflow, undoing completed steps that can be undone |
| `POST` | `/api/v1/workflows/{id}/continue-as-new` | operator | Close the open run and start its successor now |
| `GET` | `/api/v1/workflows/{id}/history` | viewer | The events of a run |
| `POST` | `/api/v1/workflows/{id}/migrate` | operator | Move an open run onto the latest definition after a clean replay |
| `POST` | `/api/v1/workflows/{id}/query` | operator | Ask a run a read-only question |
| `POST` | `/api/v1/workflows/{id}/redrive` | operator | Start a new run from a failed, terminated, cancelled or timed-out one |
| `POST` | `/api/v1/workflows/{id}/repin` | admin | Pin an open run to another build |
| `POST` | `/api/v1/workflows/{id}/replay` | operator | Replay a run's history against the definition registered now |
| `GET` | `/api/v1/workflows/{id}/runs` | viewer | The runs of the continue-as-new chain a run belongs to |
| `POST` | `/api/v1/workflows/{id}/scopes/{scope}/cancel` | operator | Cancel one cancellation scope of a running workflow |
| `POST` | `/api/v1/workflows/{id}/signal` | operator | Send a signal to a running workflow |
| `POST` | `/api/v1/workflows/{id}/steps/{step}/retry` | operator | Retry a failed activity of a running workflow |
| `POST` | `/api/v1/workflows/{id}/terminate` | operator | Terminate a running workflow at once |
| `GET` | `/api/v1/workflows/{id}/updates/{name}` | viewer | The recorded outcome of an update |
| `POST` | `/api/v1/workflows/{id}/updates/{name}` | operator | Send a validated update to a running workflow and wait for its answer |

## 6. SDK gateway routes

All take `Authorization: Bearer $JOOBQUI_SDK_TOKEN`, except the document itself. The routes marked Pro are JoobQ Pro features (as are `/sdk/jobs` and `/sdk/jobs/batch` with `unique_mode` `until_executing` or `until_executed`, and `/sdk/schedules` with `kind: "workflow"`, which the SDK clients do not send). From 0.9.0 they need no JoobQ Pro key and no route answers `402 pro_required`; a server built before 0.9.0 answers it without a key.

| Method | Path | Role | Summary |
| :--- | :--- | :--- | :--- |
| `POST` | `/api/v1/sdk/batches` | operator | Create a Pro batch of jobs with completion callbacks, filled and sealed in one call (Pro) |
| `GET` | `/api/v1/sdk/batches/{id}` | viewer | Read a Pro batch's progress: pending, succeeded and failed members (Pro) |
| `POST` | `/api/v1/sdk/blueprints` | operator | Register a workflow blueprint, versioned by its content hash (Pro) |
| `POST` | `/api/v1/sdk/jobs` | operator | Enqueue a background job onto a queue |
| `POST` | `/api/v1/sdk/jobs/batch` | operator | Enqueue up to 500 background jobs in one call |
| `GET` | `/api/v1/sdk/openapi.json` | public | Describe the Polyglot SDK Gateway API as an OpenAPI 3.1 document |
| `POST` | `/api/v1/sdk/rate-limit` | operator | Reserve one slot of a sliding-window rate limit (Pro) |
| `POST` | `/api/v1/sdk/schedules` | operator | Register a code-declared cron/recurring job or workflow schedule, idempotent by name |
| `POST` | `/api/v1/sdk/tasks/ack` | operator | Settle up to 100 task leases in one call, each completed or failed |
| `POST` | `/api/v1/sdk/tasks/heartbeat` | operator | Extend every lease a worker holds in one call and check each for cancellation |
| `POST` | `/api/v1/sdk/tasks/poll` | operator | Claim due jobs and workflow steps from unpaused queues |
| `POST` | `/api/v1/sdk/tasks/{token}/complete` | operator | Commit task completion and output |
| `POST` | `/api/v1/sdk/tasks/{token}/fail` | operator | Record structured polyglot task failure and stack frames |
| `POST` | `/api/v1/sdk/tasks/{token}/heartbeat` | operator | Extend an active task lease and check for cancellation |
| `POST` | `/api/v1/sdk/workers/register` | operator | Register or heartbeat a polyglot SDK worker |
| `POST` | `/api/v1/sdk/workers/{id}/deregister` | operator | Deregister a polyglot SDK worker on shutdown |
| `POST` | `/api/v1/sdk/workflows` | operator | Start a durable workflow execution (Pro) |
| `GET` | `/api/v1/sdk/workflows/{id}` | viewer | Describe one workflow run: status, output, failure and search attributes (Pro) |
| `GET` | `/api/v1/sdk/workflows/{id}/history` | viewer | The events of a workflow run, after `after_seq`, at most `limit` (Pro) |
| `POST` | `/api/v1/sdk/workflows/{id}/query` | operator | Ask a workflow run a read-only question (Pro) |
| `GET` | `/api/v1/sdk/workflows/{id}/result` | viewer | The outcome of a workflow, following continue-as-new; waits up to `wait_ms` for it to close (Pro) |
| `POST` | `/api/v1/sdk/workflows/{id}/search-attributes` | operator | Set and remove search attributes of a workflow's open run (Pro) |
| `POST` | `/api/v1/sdk/workflows/{id}/signal` | operator | Deliver an asynchronous signal to a running workflow (Pro) |
| `POST` | `/api/v1/sdk/workflows/{id}/updates` | operator | Send an update to a running workflow and wait for its outcome (Pro) |
