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
**Secret files (`_FILE`)**: in `joobqui-selfhosted`, `DATABASE_URL`, `SESSION_SECRET`, `REDIS_URL` and `JOOBQUI_SDK_TOKEN` also accept `<NAME>_FILE`, a path whose trimmed contents become the value. Setting both `<NAME>` and `<NAME>_FILE` stops the server at start (`Set either NAME or NAME_FILE.`).
{% endhint %}

---

## 1. Core Server & Networking

| Variable | Default | Bounds / Format | Description |
| :--- | :--- | :--- | :--- |
| `HOST` | `0.0.0.0` | IP / Hostname | Bind address (`127.0.0.1` for loopback only). |
| `PORT` | `4000` | `1..65535` | HTTP port (`fly.toml` sets `8080`). |
| `CRYSTAL_ENV` | `development` | `development` \| `production` | `production` loads `config/joobq.production.yml`, enables HSTS, and enforces startup secret checks. |
| `JOOBQUI_PUBLIC_URL` | *none* | `https://...` | Base URL for password-reset/verification links and OIDC callback (`JOOBQUI_PUBLIC_URL/api/v1/auth/oidc/callback`). |
| `JOOBQUI_CLIENT_IP_HEADER` | *none* | Header name | The header a trusted reverse proxy sets to the caller's address, for rate limits: `CF-Connecting-IP` behind Cloudflare (or Render), `X-Real-IP` behind nginx, `Fly-Client-IP` on Fly. Leave it unset when clients connect directly. Only an IP-shaped value is used, and a list only for `X-Forwarded-For` (see `JOOBQUI_TRUSTED_PROXIES`); otherwise the socket's peer address is. |
| `JOOBQUI_TRUSTED_PROXIES` | `1` | Integer 1 to 10 | How many reverse proxies append to `X-Forwarded-For`, when that is the client address header: the caller is the entry that many places from the right (never the first, which the caller writes). Not used for a header that holds one address. |
| `JOOBQUI_UI_DIR` | `public/ui` | Directory path | Directory from which the static Nuxt console is served under `/ui/`. |
| `JOOBQUI_BOOT_WAIT_SECONDS` | `60` | `0..3600` | Seconds to retry PostgreSQL/Redis connections at startup before exiting with status `1`. |
| `LOG_LEVEL` | `INFO` | `DEBUG` \| `INFO` \| `WARN` \| `ERROR` | Standard Crystal log level. |
| `CRYSTAL_WORKERS` | Crystal default | Integer | Number of Crystal runtime worker threads. |

---

## 2. PostgreSQL & Redis Connections

| Variable | Default | Bounds / Format | Description |
| :--- | :--- | :--- | :--- |
| `DATABASE_URL` | **Required** | `postgresql://...` | PostgreSQL connection URL for accounts, tokens, audit log, notification channels, and migrations. |
| `JOOBQUI_DB_POOL_SIZE` | `20` | `2..500` | Max PostgreSQL connections per instance (`max_pool_size`). |
| `JOOBQUI_DB_IDLE_POOL_SIZE` | `min(pool size, 10)` | `1..500` | Max idle PostgreSQL connections (`max_idle_pool_size`). |
| `JOOBQUI_DB_CHECKOUT_TIMEOUT` | `5.0` | Seconds | Timeout waiting for a pooled PostgreSQL connection. |
| `REDIS_URL` | *none* | `redis://`, `rediss://`, `unix://` | Full Redis URL (applied to both JoobQUI and JoobQ's internal store). |
| `REDIS_HOST`, `REDIS_PORT` | `localhost`, `6379` | Host, Port | Redis host and port when `REDIS_URL` is not used. |
| `REDIS_USER`, `REDIS_PASS` | *none* | String | Redis ACL username and password (`REDIS_PASS` overrides YAML). |
| `REDIS_TLS` | `false` | Boolean | Enable TLS when connecting via `REDIS_HOST` / `REDIS_PORT`. |
| `REDIS_TLS_VERIFY` | `true` | Boolean | Verify the Redis TLS certificate chain and that it was issued for the host (`false` turns both off and logs a startup warning). |
| `REDIS_CA_FILE` | *none* | File path | CA bundle added to the system's authorities for verifying Redis TLS certificates. |
| `REDIS_POOL_SIZE` | `200` (YAML) / `500` | Integer | Redis connection pool size. |
| `REDIS_POOL_TIMEOUT` | `2.0` | Seconds | Redis connection pool checkout timeout. |

---

## 3. Authentication, Sessions, MFA & OIDC

| Variable | Default | Bounds / Format | Description |
| :--- | :--- | :--- | :--- |
| `SESSION_SECRET` | **Required** | 32+ chars in prod | Signs and encrypts session cookies (cannot be a single repeated character in production). |
| `JOOBQUI_SECRETS_KEY` | `SESSION_SECRET` | random string | Seals notification channel URLs/keys and TOTP 2FA secrets (AES-256-GCM). **Required in production before enabling 2FA.** |
| `JOOBQUI_SESSION_TTL_MINUTES` | `60` | `5..1440` | Session cookie lifetime from sign-in (minutes; no idle timeout). |
| `JOOBQUI_STREAM_PING_SECONDS` | `25` | `1..3600` | How often WebSocket streams re-verify session validity. |
| `JOOBQUI_SIGNUP` | `closed` | `closed` \| `invite` \| `open` | Controls `POST /api/v1/accounts` sign-up policy. |
| `JOOBQUI_REQUIRE_EMAIL_VERIFICATION` | `false` | Boolean | Require email confirmation for open sign-ups (requires SMTP and `JOOBQUI_PUBLIC_URL`). |
| `JOOBQUI_ACCOUNT_PASSWORD` | *none* | 8..72 bytes | Password read by `accounts:create` CLI task when run non-interactively. |
| `JOOBQUI_API_TOKEN` | *none* | Plain token | One plaintext API token, added to `JOOBQUI_API_TOKENS` with the role in `JOOBQUI_API_TOKEN_ROLE`. |
| `JOOBQUI_API_TOKEN_ROLE` | `admin` | `viewer`, `operator`, `admin` | Role of `JOOBQUI_API_TOKEN`. |
| `JOOBQUI_API_TOKENS` | *none* | `sha256[:role],...` | Comma-separated SHA-256 token hashes with optional `:viewer`, `:operator` (default), or `:admin`; an unknown role name means viewer. |
| `JOOBQUI_ALLOW_ENV_TOKEN_ADMIN` | `false` | Boolean | Allow an `:admin` token from `JOOBQUI_API_TOKENS` to manage users and tokens. |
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
| `JOOBQ_PRO_LICENSE` | *none* | License string (Ed25519-signed JWT) | JoobQ Pro licence key read by `joobq-pro` 0.3.0+, verified offline against the baked public key. Gates the Pro features (workflow engine, workflow schedules, rate limiter, the `until_executing`/`until_executed` unique-job modes, batches with callbacks, timeouts, alerting, metrics export). **Core runs without it** — queues, jobs, dead letters, workers and plain-job schedules keep working; only the Pro-backed routes answer `402 pro_required` and `GET /api/v1/capabilities` reports `features.pro: false`. A licensed deployment receives its paid key with the licence check-in (the web process stores it in Redis and `--worker` processes, which need the same `/data` volume and environment, re-read it every 15 minutes). A key set here (or via `JOOBQ_PRO_LICENSE_FILE`) is used only if it was issued to the licence's organization, and a paid key only to the licence's deployment; in practice that is the organization's 14-day trial key. Any other key, and every developer key, is ignored with a log line. |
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

## 6. Licensing (self-hosted)

| Variable | Default | Description |
| :--- | :--- | :--- |
| `JOOBQUI_DATA_DIR` | `/data` | Where the setup page saves its settings, encrypted (`joobqui.conf`): the licence from **Sign in with JoobQ**, the connections, and the secrets the server generates (`SESSION_SECRET`, `JOOBQUI_SECRETS_KEY`, `JOOBQUI_PAYLOAD_KEYS`). Mount a volume there and back it up with the database. A variable set in the environment always wins over a saved value. |
| `JOOBQUI_BOOTSTRAP_KEY` | a generated `joobqui.key` beside the file | The key of the saved settings file (32 bytes, base64). |
| `JOOBQUI_SETUP` | on | `off` skips the setup page. The page opens when nothing configures the server, or whenever it has no licence yet (then only to **Sign in with JoobQ**); with `off`, a server without a licence refuses to start and says to sign in with JoobQ. |
| `JOOBQUI_DEPLOYMENT_NAME` | *none* | The name the server proposes to the portal when it connects (shown in the portal's list of servers). |
| `JOOBQUI_ENROLLMENT_TOKEN`, `JOOBQUI_ENROLLMENT_TOKEN_FILE` | none | Unattended installs: an enrollment token from the portal's licensing page. A web process with no licence connects itself with it before starting (needs `JOOBQUI_PUBLIC_URL`); with the connections in the environment too there is no setup page. A secret: single use and 24 hours by default; removed from the process environment once tried. |
| `JOOBQUI_PORTAL_URL` | `https://app.joobq.io` | Development and CI builds only (a release build ignores it): the portal the server connects to and checks in with. |
| `JOOBQUI_LICENSE_PUBLIC_KEYS`, `JOOBQUI_LICENSE_PUBLIC_KEYS_FILE` | the compiled-in keys | Development and CI builds only: the keys a licence is verified against. |
| `JOOBQUI_LICENSE_DEV_BYPASS` | off | With a `-Ddev_bypass` build, `1`, `true`, `yes` or `on` skips licensing for local development; with `CRYSTAL_ENV=production` the server refuses to start. |

There is no licence key variable: the server gets its licence when an organization admin approves the code its setup page shows after **Sign in with JoobQ** (or `joobqui-selfhosted connect`), or with an enrollment token (see [Get a licence and connect your deployment](../how-to/get-a-licence-and-connect.md)). It checks in with the portal every 15 minutes; if the portal cannot be reached, a paid period is not ended for up to 7 days after the last successful check-in.

---

## 7. JoobQ YAML configuration (example)

When `CRYSTAL_ENV=production` (or when `JOOBQ_CONFIG_FILE` points to a YAML file), JoobQ loads queues, middlewares, Redis pool defaults, and schedulers:

{% code title="joobq.yml (an example; the shipped config/joobq.production.yml differs)" lineNumbers="true" %}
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
