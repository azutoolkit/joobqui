---
description: >-
  How JoobQUI protects job payloads with substring masking and AES-256-GCM
  encryption, signs 30-second zero-trust operations grants, enforces fail-closed
  auditing, and prevents SSRF.
icon: shield-halved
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

# Security Model, Zero-Trust Grants & Governance

Operating background job queues and workflows means handling high-privilege infrastructure: job payloads often contain customer data, and queue controls can pause production pipelines.

This page explains how JoobQUI defends your data, your credentials, and your audit trail.

---

## 1. Defense-in-Depth for Job & Workflow Data

JoobQUI provides three distinct layers of protection for job and workflow payloads:

```mermaid
flowchart LR
    subgraph Layer1["1. Field Encryption at Rest (Optional)"]
        E1["encrypted_property + JOOBQUI_PAYLOAD_KEYS<br/>(AES-256-GCM in Redis, DLQ & Backups)"]
    end

    subgraph Layer2["2. Automatic Key Redaction (Always On)"]
        E2["JobPayload::SECRET_KEYS Substring Match<br/>(Masks password, token, secret, auth, key...)"]
    end

    subgraph Layer3["3. Archive Redaction (Default On)"]
        E3["JOOBQUI_WORKFLOW_ARCHIVE_REDACT=true<br/>(Strips payloads & masks errors on disk)"]
    end

    Layer1 --> Layer2 --> Layer3
```

{% hint style="info" %}
**Why Is My Argument Named `author` Masked?**
To make sure no secret accidentally leaks into the console, WebSocket stream, or API responses, `JobPayload::SECRET_KEYS` checks every JSON key name by **case-insensitive substring** after normalizing `-` and spaces to `_`.
Because `author` contains the substring `auth` (just like `authorization` or `oauth_token`), JoobQUI masks its value!
If a business field is not a secret and you want operators to read it in the console, name it `writer`, `created_by`, or `creator` instead of `author`.
{% endhint %}

### Masking vs. Field Encryption (`encrypted_property`)
- **Key Masking** happens when JoobQUI *reads* data from Redis to show in the console or API. The value in Redis is still plain text so workers can read it without keys.
- **Field Encryption (`encrypted_property`)** seals the field with AES-256-GCM *before* it is written to Redis (`JOOBQUI_PAYLOAD_KEYS`). Even someone with direct `redis-cli` access or a Redis RDB backup only sees authenticated ciphertext, and the console displays `"[encrypted]"`.

---

## 2. Zero-Trust Signed Operations Grants

When you connect the SaaS Console to a **Private Operations Service (`bin/joobqui-agent`)**, how does `joobqui-agent` know a request actually came from an authorized user in your organization?

```mermaid
sequenceDiagram
    autonumber
    actor User as Operator Browser
    participant SaaS as JoobQUI SaaS Control Plane
    participant Agent as joobqui-agent (Operations::Gate)

    User->>SaaS: POST /v1/environments/:env/console/api/v1/queues/email/pause
    SaaS->>SaaS: 1. Verify session, MFA, org membership & operator role
    SaaS->>SaaS: 2. Write "pending" audit intent row in SaaS PostgreSQL
    SaaS->>SaaS: 3. Mint 30s single-use Grant signed with env's secret:<br/>HMAC(org_id + env_id + actor + role + method + path + query + sha256(body) + nonce + exp)
    SaaS->>Agent: Forward HTTPS request + Signed Grant Header
    Agent->>Agent: 4. Verify TLS, org/env match, 30s expiry, body hash & non-replay ledger
    Agent->>Agent: 5. Execute queue pause & return response
    Agent-->>SaaS: 200 OK
    SaaS->>SaaS: 6. Record audit outcome in SaaS PostgreSQL
    SaaS-->>User: 200 OK
```

- **Bound to the Exact Request**: A grant signed for `POST /api/v1/queues/email/pause` cannot be altered in transit to pause another queue or call `/dlq/delete`—the method, path, query string, and SHA-256 hash of the body are all covered by the signature.
- **30-Second Lifetime & Replay Protection**: Each grant carries a unique nonce and expires after 30 seconds. `Operations::Gate` tracks consumed nonces so a captured request cannot be replayed.
- **No Blind Retries on Mutations**: Operational mutations are never automatically retried by the proxy on network timeouts, preventing accidental double execution.

---

## 3. Fail-Closed Critical Auditing

In many applications, audit logging is a best-effort afterthought after an action has already taken place. In JoobQUI, **security-critical mutations are fail-closed**:

1. Before changing a user's role, deactivating or erasing an account, resetting 2FA, creating/revoking a token, or modifying a notification channel, JoobQUI first writes a **`pending` intent row** to the `audit_events` table in PostgreSQL (`req.audit(..., critical: true)`).
2. **If that intent row cannot be written, JoobQUI refuses the action with `503 Service Unavailable` and changes nothing.**
3. Once the action completes (or fails), the audit record is updated with the final outcome.

---

## 4. Atomic Security Resets (`SecurityReset`)

Whenever an account's credentials can no longer be trusted—specifically during:
- A **Password Reset** (`AccountRecovery`)
- An admin or CLI **2FA Reset** (`accounts:mfa:reset` / `POST /users/:id/mfa/reset`)
- Linking an existing account to **OIDC Single Sign-On** (`SsoAccounts#link_existing`)

JoobQUI runs `SecurityReset.run(account_id)`, which atomically:
1. **Revokes every API token** created by that account (because an API token has no second factor of its own and would otherwise remain valid for an attacker).
2. **Ends all active browser sessions** for that account in Redis (`joobqui:sessions-ended:<id>`).
3. **Evicts in-memory standing and MFA caches** (`AccountStanding` and `MfaGate`).

---

## 5. SSRF Protection on Outbound Webhooks & Slack Channels

Because administrators can configure custom URLs for Slack and Webhook alert channels, JoobQUI protects your internal network against Server-Side Request Forgery (SSRF) on **every single delivery** (`Notifications::Egress`):
1. Only `https://` URLs are allowed (unless `JOOBQUI_ALLOW_PRIVATE_WEBHOOKS=true` in local development).
2. Before connecting, JoobQUI resolves the hostname's DNS records and rejects any IPv4 or IPv6 address (including IPv4-mapped IPv6 addresses) in private (`10.0.0.0/8`, `172.16.0.0/12`, `192.168.0.0/16`), loopback (`127.0.0.0/8`, `::1`), link-local (`169.254.0.0/16` cloud metadata endpoints!), carrier-grade NAT, multicast, or reserved ranges.
3. The HTTP client connects directly to the verified IP address and **never follows HTTP redirects**, preventing DNS rebinding and open-redirect bypasses.
