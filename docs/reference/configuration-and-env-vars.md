---
description: >-
  Complete reference tables for all JOOBQUI_*, REDIS_*, SMTP_*, and DATABASE_URL
  environment variables, _FILE secret paths, and config/joobq.production.yml.
icon: sliders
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

# Configuration & Environment Variables

JoobQUI reads server configuration from environment variables and JoobQ queue/schedule settings from `config/joobq.production.yml` (when `CRYSTAL_ENV=production`).

{% hint style="info" %}
**Secret File Support (`_FILE`)**: A `<NAME>_FILE` variable holds the path of a file whose trimmed text becomes `<NAME>`. Setting both `<NAME>` and `<NAME>_FILE` stops the start (`Set either NAME or NAME_FILE.`), and so does an unreadable file. The list is fixed per entry point:

- **Licensed self-hosted (`joobqui-selfhosted`)**: `DATABASE_URL`, `SESSION_SECRET`, `REDIS_URL`, `JOOBQUI_LICENSE`, `JOOBQUI_SAAS_CLIENT_SECRET`, `JOOBQUI_SDK_TOKEN`. `JOOBQUI_SECRETS_KEY` has no `_FILE` form.
- **SaaS control plane (`joobqui-control-plane`)**: `DATABASE_URL`, `JOOBQUI_ENCRYPTION_KEYS`, and `JOOBQUI_METRICS_TOKEN` (not read when `JOOBQUI_AUTH_MODE=authly`).
{% endhint %}

---

## 1. Core Server & Networking

| Variable | Default | Bounds / Format | Description |
| :--- | :--- | :--- | :--- |
| `HOST` | `0.0.0.0` | IP / Hostname | Bind address (`127.0.0.1` for loopback only). |
| `PORT` | `4000` | `1..65535` | HTTP port (`fly.toml` sets `8080`). |
| `CRYSTAL_ENV` | `development` | `development` \| `production` | `production` loads `config/joobq.production.yml`, enables HSTS, and enforces startup secret checks. |
| `JOOBQUI_PUBLIC_URL` | *none* | `https://...` | Base URL for password-reset/verification links and OIDC callback (`JOOBQUI_PUBLIC_URL/api/v1/auth/oidc/callback`). |
| `JOOBQUI_CLIENT_IP_HEADER` | *none* | Header name | Trusted reverse-proxy client IP header (e.g., `Fly-Client-IP` or `X-Forwarded-For`) for rate limiting. |
| `JOOBQUI_UI_DIR` | `public/ui` | Directory path | Directory from which the static Nuxt console is served under `/ui/`. |
| `JOOBQUI_BOOT_WAIT_SECONDS` | `60` | `0..3600` | Seconds to retry PostgreSQL/Redis connections at startup before exiting with status `1`. |
| `LOG_LEVEL` | `INFO` | `DEBUG` \| `INFO` \| `WARN` \| `ERROR` | Standard Crystal log level. |
| `CRYSTAL_WORKERS` | Crystal default | Integer | Number of Crystal runtime worker threads. |

---

## 2. PostgreSQL & Redis Connections

| Variable | Default | Bounds / Format | Description |
| :--- | :--- | :--- | :--- |
| `DATABASE_URL` | **Required** | `postgresql://...` | PostgreSQL connection URL for accounts, tokens, audit log, notification channels, and migrations. |
| `JOOBQUI_DB_POOL_SIZE` | `20` | `2..500` (`2..100` on SaaS) | Max PostgreSQL connections per instance (`max_pool_size`). |
| `JOOBQUI_DB_IDLE_POOL_SIZE` | `10` | `1..pool_size` | Max idle PostgreSQL connections (`max_idle_pool_size`). |
| `JOOBQUI_DB_CHECKOUT_TIMEOUT` | `5.0` | Seconds | Timeout waiting for a pooled PostgreSQL connection. |
| `REDIS_URL` | *none* | `redis://`, `rediss://`, `unix://` | Full Redis URL (applied to both JoobQUI and JoobQ's internal store). |
| `REDIS_HOST`, `REDIS_PORT` | `localhost`, `6379` | Host, Port | Redis host and port when `REDIS_URL` is not used. |
| `REDIS_USER`, `REDIS_PASS` | *none* | String | Redis ACL username and password (`REDIS_PASS` overrides YAML). |
| `REDIS_TLS` | `false` | Boolean | Enable TLS when connecting via `REDIS_HOST` / `REDIS_PORT`. |
| `REDIS_TLS_VERIFY` | `true` | Boolean | Verify Redis TLS certificate chain (`false` logs a startup warning). |
| `REDIS_CA_FILE` | *none* | File path | Custom CA bundle for verifying Redis TLS certificates. |
| `REDIS_POOL_SIZE` | `200` (YAML) / `500` | Integer | Redis connection pool size. |
| `REDIS_POOL_TIMEOUT` | `2.0` | Seconds | Redis connection pool checkout timeout. |

---

## 3. Authentication, Sessions, MFA & OIDC

| Variable | Default | Bounds / Format | Description |
| :--- | :--- | :--- | :--- |
| `SESSION_SECRET` | **Required** | 32+ chars in prod | Signs and encrypts session cookies (cannot be a single repeated character in production). |
| `JOOBQUI_SECRETS_KEY` | `SESSION_SECRET` | 32+ chars | Seals notification channel URLs/keys and TOTP 2FA secrets (AES-256-GCM). **Required in production before enabling 2FA.** |
| `JOOBQUI_SESSION_TTL_MINUTES` | `60` | `5..1440` | Session cookie lifetime from sign-in (minutes; no idle timeout). |
| `JOOBQUI_STREAM_PING_SECONDS` | `25` | `1..3600` | How often WebSocket streams re-verify session validity. |
| `JOOBQUI_SIGNUP` | `closed` | `closed` \| `invite` \| `open` | Controls `POST /api/v1/accounts` sign-up policy. |
| `JOOBQUI_REQUIRE_EMAIL_VERIFICATION` | `false` | Boolean | Require email confirmation for open sign-ups (requires SMTP and `JOOBQUI_PUBLIC_URL`). |
| `JOOBQUI_ACCOUNT_PASSWORD` | *none* | 8..72 bytes | Password read by `accounts:create` CLI task when run non-interactively. |
| `JOOBQUI_API_TOKENS` | *none* | `sha256[:role],...` | Comma-separated SHA-256 token hashes with optional `:viewer`, `:operator` (default), or `:admin`. |
| `JOOBQUI_API_TOKEN` | *none* | String | One plain bearer token for scripts. It is hashed at start and added to the `JOOBQUI_API_TOKENS` entries. |
| `JOOBQUI_API_TOKEN_ROLE` | `admin` | `viewer` \| `operator` \| `admin` | Role of `JOOBQUI_API_TOKEN`. Without this variable the token is an **admin**; set it to the least role the script needs. |
| `JOOBQUI_ALLOW_ENV_TOKEN_ADMIN` | `false` | Boolean | Allow an `:admin` token from `JOOBQUI_API_TOKENS` to manage users and tokens. |
| `JOOBQUI_SESSION_IDLE` | *none* | n/a | Not supported. When set, the server logs a warning and ignores it; sessions end `JOOBQUI_SESSION_TTL_MINUTES` after sign-in. |
| `JOOBQUI_SDK_TOKEN` | *none* | String | Bearer token of the SDK gateway (`/api/v1/sdk/*`) for every SDK worker and producer; unset, the gateway answers `503 sdk_token_not_configured`. Also `JOOBQUI_SDK_TOKEN_FILE`. |
| `JOOBQUI_MFA_REQUIRED_ROLES` | *none* | `admin,operator` | Comma-separated roles that must enrol TOTP 2FA at sign-in. |
| `JOOBQUI_MFA_SSO_EXEMPT` | `false` | Boolean | Exempt OIDC single sign-on sessions from local TOTP enrollment. |
| `JOOBQUI_OIDC_ISSUER` | *none* | `https://...` | OIDC provider issuer URL (enables SSO when set along with Client ID, Secret, and Public URL). |
| `JOOBQUI_OIDC_CLIENT_ID` | *none* | String | OIDC Client ID. |
| `JOOBQUI_OIDC_CLIENT_SECRET` | *none* | String | OIDC Client Secret. |
| `JOOBQUI_OIDC_NAME` | `Single sign-on` | Max 40 chars | Label displayed on the SSO sign-in button. |
| `JOOBQUI_OIDC_SCOPES` | `openid email profile` | Space-separated | Requested OIDC scopes (must include `openid`). |
| `JOOBQUI_OIDC_GROUPS_CLAIM` | `groups` | Claim name | ID token claim read for group-to-role mapping. |
| `JOOBQUI_OIDC_ROLE_MAP` | *none* | `grp=role,*=viewer` | Maps IdP groups to `viewer`, `operator`, or `admin` (empty refuses all sign-ins). |
| `JOOBQUI_OIDC_ALLOWED_DOMAINS` | *none* (all) | `acme.com,example.org` | Comma-separated allowed email domains for OIDC sign-in. |
| `JOOBQUI_OIDC_AUTO_CREATE` | `true` | Boolean | Automatically create an account on first OIDC sign-in. |
| `JOOBQUI_OIDC_LINK_BY_EMAIL` | `false` | Boolean | Link existing verified local accounts by matching email (resets password/2FA/tokens). |
| `JOOBQUI_OIDC_ONLY` | `false` | Boolean | Disable password sign-in for everyone except `admin` accounts. |
| `JOOBQUI_OIDC_ALLOW_PRIVATE_HOSTS` | `false` | Boolean | Allow HTTP / private IP OIDC issuers (development only). |

---

## 4. Payload Encryption, Workflows, Retention & Archives

| Variable | Default | Bounds / Format | Description |
| :--- | :--- | :--- | :--- |
| `JOOBQUI_PAYLOAD_KEYS` | *none* | `id:key,id2:key2` | 32-byte keys (64 hex or base64) for `encrypted_property` job fields. First key seals; all open. |
| `JOOBQUI_ALLOW_PLAINTEXT_PAYLOADS` | `false` | Boolean | Allow workers to run `encrypted_property` jobs whose payload was stored in plain text during migration. |
| `JOOBQ_PRO_LICENSE` | *none* | License string | License key read by `joobq-pro`. |
| `JOOBQ_PRO_BUILD_ID` | *none* | Build identifier | Worker build ID read by `joobq-pro` workflow workers for build pinning. |
| `JOOBQUI_WORKFLOW_SCHEDULER` | `false` | Boolean | Run the `joobq-pro` workflow scheduler loop inside the web process. |
| `JOOBQUI_WORKFLOW_ATTRIBUTES` | *none* | `name:type,...` | Search attributes to register at startup (`keyword`, `int`, `float`, `bool`, `time`). |
| `JOOBQUI_AUDIT_RETENTION_DAYS` | `365` | `>= 1` days | Days to retain `audit_events` rows in PostgreSQL. |
| `JOOBQUI_DLQ_RETENTION_DAYS` | *kept forever* | `1..36500` (`0` = off) | Days to retain dead letters before automatic pruning. |
| `JOOBQUI_WORKFLOW_RETENTION_DAYS` | *kept forever* | `1..36500` (`0` = off) | Days to retain finished workflows in Redis before pruning (and optional archiving). |
| `JOOBQUI_RETENTION_BATCH` | `500` | `1..5000` | Items pruned per batch (up to 20 batches per pass). |
| `JOOBQUI_RETENTION_INTERVAL_MINUTES` | `60` | `1..1440` | Minutes between dead-letter and workflow retention passes. |
| `JOOBQUI_WORKFLOW_ARCHIVE_DIR` | *none* | Directory path | Persistent directory where finished runs are archived (`.json.gz`) before Redis deletion. |
| `JOOBQUI_WORKFLOW_ARCHIVE_MAX_RUNS` | `50000` | `1..200000` | Maximum archived run files kept on disk (oldest dropped beyond limit). |
| `JOOBQUI_WORKFLOW_ARCHIVE_MAX_BYTES` | `16777216` (16 MiB) | `65536..67108864` | Maximum uncompressed JSON size of a single archived run (up to 64 MiB). |
| `JOOBQUI_WORKFLOW_ARCHIVE_REDACT` | `true` | Boolean | Redact secret-looking keys and strip payloads in archived files (`false` keeps payloads for replay). |

---

## 5. Alerts, Webhooks & SMTP

| Variable | Default | Bounds / Format | Description |
| :--- | :--- | :--- | :--- |
| `JOOBQUI_ALERT_NOTIFICATIONS` | `on` | `on` \| `off` | Set to `off` to prevent an instance from acquiring the alert notification lease. |
| `JOOBQUI_ALLOW_PRIVATE_WEBHOOKS` | `false` | Boolean | Allow HTTP and private/loopback IP addresses for webhook and Slack channels (dev only). |
| `SMTP_HOST`, `SMTP_PORT` | `smtp.example.com`, `587` | Host, Port | SMTP server (STARTTLS required; inactive while set to `smtp.example.com`). |
| `SMTP_USERNAME`, `SMTP_PASSWORD` | *empty* | Credentials | SMTP login credentials (mail is disabled when `SMTP_USERNAME` is empty). |
| `SMTP_FROM`, `SMTP_FROM_NAME` | `noreply@joobq.io`, `JoobQ` | Email, Name | Sender address and display name for transactional and alert emails. |

---

## 6. SaaS Control Plane, Private Agent & Licensing Variables

| Variable | Product | Description |
| :--- | :--- | :--- |
| `JOOBQUI_ENCRYPTION_KEYS` | SaaS (`joobqui`) | Ordered `id:base64` (32-byte) key ring for sealing tenant environment credentials. |
| `JOOBQUI_METRICS_TOKEN` | SaaS (`joobqui`) | 32+ character bearer token required to scrape `/metrics` on SaaS. |
| `JOOBQUI_OPERATIONS_SERVICES_FILE` | SaaS (`joobqui`) | Path to JSON file mapping `(organization_id, environment_id)` to private `joobqui-agent` origins and secret files. |
| `JOOBQUI_OPERATIONS_ORGANIZATION_ID` | Agent (`joobqui-agent`) | UUID of the organization this private operations service belongs to. |
| `JOOBQUI_OPERATIONS_ENVIRONMENT_ID` | Agent (`joobqui-agent`) | UUID of the environment this private operations service serves. |
| `JOOBQUI_OPERATIONS_SECRET_FILE` | Agent (`joobqui-agent`) | Path to the shared 32-byte HMAC secret verifying SaaS operations grants. |
| `JOOBQUI_SAAS_ISSUER` | Self-Hosted (`joobqui-selfhosted`) | HTTPS origin of the SaaS control plane (`https://console.example.com`). |
| `JOOBQUI_SAAS_ORGANIZATION_ID` | Self-Hosted (`joobqui-selfhosted`) | Organization UUID that owns the self-hosted deployment license. |
| `JOOBQUI_SAAS_CLIENT_ID` | Self-Hosted (`joobqui-selfhosted`) | Registered deployment UUID issued by SaaS. |
| `JOOBQUI_LICENSE` | Self-Hosted (`joobqui-selfhosted`) | The licence key (a `jq_lic_` token). Wins over the baked-in file. Set it or `JOOBQUI_LICENSE_FILE`, not both. |
| `JOOBQUI_LICENSE_FILE` | Self-Hosted (`joobqui-selfhosted`) | Path of a file holding the licence key. |
| `JOOBQUI_LICENSE_PATH` | Self-Hosted (`joobqui-selfhosted`) | Path of the baked-in licence file when neither variable above is set. Default `/app/config/license.key`. |
| `JOOBQUI_PUBLIC_ORIGIN` | Self-Hosted (`joobqui-selfhosted`) | Overrides the origin the licence key carries (an HTTPS origin). |
| `JOOBQUI_LICENSE_DEV_BYPASS` | Self-Hosted (`joobqui-selfhosted`) | `1`, `true`, `yes` or `on` skips the licence check, for local development only. With `CRYSTAL_ENV=production` the server refuses to start while it is on. |

The licence is looked up in this order: a renewed token the server stored in Redis, then `JOOBQUI_LICENSE` or `JOOBQUI_LICENSE_FILE`, then the baked-in file, then the development bypass, then the older `JOOBQUI_SAAS_*` settings.

---

## 7. JoobQ YAML Configuration (`config/joobq.production.yml`)

When `CRYSTAL_ENV=production` (or when `JOOBQ_CONFIG_FILE` points to a YAML file), JoobQ loads queues, middlewares, Redis pool defaults, and schedulers:

{% code title="config/joobq.production.yml" lineNumbers="true" %}
```yaml
joobq:
  settings:
    default_queue: "default"
    retries: 5
    timeout: "30 seconds"
    timezone: "UTC"
    worker_batch_size: 50

  queues:
    email:
      job_class: "EmailJob"
      workers: 3
    sealed_email:
      job_class: "SealedEmailJob"
      workers: 1

  middlewares:
    - type: "throttle"
    - type: "retry"
    - type: "timeout"

  schedulers:
    - timezone: "Europe/Madrid"
      cron_jobs:
        - pattern: "0 8 * * 1-5"
          job: "EmailJob"
          args: {queue: "email", email: "ops@example.com"}
      recurring_jobs:
        - interval: "90 seconds"
          job: "TestJob"
```
{% endcode %}
