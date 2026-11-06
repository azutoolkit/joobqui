---
description: >-
  Who can do what in JoobQ and JoobQUI: tokens and roles, the audit log, masked
  and sealed payloads, and the network checks on outgoing webhooks.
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

# Security model

*Explanation · Core · JoobQUI*

Every way into JoobQ's data asks for a credential and a role, and JoobQUI records every state-changing call to `/api/v1` in its audit log (SDK workers' task and registration calls excepted). Payloads are protected twice: secret-looking fields are masked wherever JoobQUI shows them, and fields you declare sealed are encrypted before they reach Redis.

## When to use it

- **Give support staff read-only access.** A viewer can see queues, jobs and runs, and is refused any change with `403 forbidden_role`.
- **Keep card numbers out of Redis backups.** Declare the field with `encrypted_property`; Redis stores ciphertext.
- **Answer "who redrove these 500 jobs?".** The audit log records the caller, the action and its outcome.

## How it works

```mermaid
flowchart LR
  C[Caller: session, API token or SDK token] --> A{authenticated?}
  A -->|no| R401[401]
  A -->|yes| B{role high enough for the route?}
  B -->|no| R403[403 forbidden_role]
  B -->|yes| D[action]
  D --> L[(audit row)]
```

In JoobQUI's `/api/v1`, a `GET` needs the viewer role and other methods need operator, unless a route asks for more; routes that manage access (users, tokens, audit, notification channels) need admin. Some changes are critical: JoobQUI writes a `pending` audit row first, and refuses the action with `503` if that row cannot be written. Core's own management API (`/joobq/*`) is off by default and has three bearer tokens of its own.

## Example

Calls against a self-hosted JoobQUI with no token and with a viewer API token:

```sh
$ curl -s -o /dev/null -w "%{http_code}\n" $JOOBQUI/api/v1/queues
401
$ curl -s -o /dev/null -w "%{http_code}\n" -H "Authorization: Bearer $VIEWER_TOKEN" $JOOBQUI/api/v1/queues
200
$ curl -s -X POST -H "Authorization: Bearer $VIEWER_TOKEN" $JOOBQUI/api/v1/queues/invoices/pause
{"error":{"code":"forbidden_role","message":"Insufficient permissions","details":null,"request_id":"req_1793928679873_4facae3587f7702c"}}
```

## Options

| Control | Where | Default | Description |
| --- | --- | --- | --- |
| Roles | JoobQUI | viewer for `GET`, operator for writes | `viewer`, `operator`, `admin`; admin for access management |
| `JOOBQUI_API_TOKENS` | JoobQUI env | none | SHA-256 hashes of API tokens, each with `:viewer`, `:operator` or `:admin`; no role means operator |
| `JOOBQUI_SDK_TOKEN` | JoobQUI env | none | Only for `/api/v1/sdk/*`, acting as operator |
| `JOOBQ_API_READER_TOKEN`, `_OPERATOR_`, `_ADMIN_` | Core env | none | Core management API tokens, at least 32 bytes each; reader for `GET`, admin for `DELETE`, `/reset` and `/config`, operator otherwise |
| Masked keys | JoobQUI | always on | Argument names containing `password`, `passwd`, `pwd`, `secret`, `token`, `api_key`, `apikey`, `authorization`, `auth`, `bearer`, `cookie`, `credential`, `private_key` or `dsn` are masked |
| `encrypted_property` | Core job | off | The field is sealed with AES-256-GCM before it is stored; JoobQUI shows `[encrypted]` |
| Webhook egress | JoobQUI alerts | `https` only | The host is resolved and private, loopback and link-local addresses are refused; redirects are not followed; `JOOBQUI_ALLOW_PRIVATE_WEBHOOKS=true` is for development |

{% hint style="info" %}
**Why is `author` masked?** Matching is a case-insensitive substring after turning `-` and spaces into `_`, so `author` matches `auth`. Name a field you want to read in the console `created_by` instead.
{% endhint %}

{% hint style="warning" %}
Masking happens when JoobQUI reads a payload; the value in Redis is still plain text. Anything that must not be readable with Redis access has to be sealed with `encrypted_property`.
{% endhint %}

## Next steps

- [Configure RBAC, SSO and MFA](../how-to/configure-rbac-sso-and-mfa.md): set up roles and sign-in.
- [Seal sensitive job payloads](../how-to/seal-sensitive-job-payloads.md): encrypt fields.
- [Console pages and role permissions](../reference/console-and-rbac-matrix.md): what each role can do.
