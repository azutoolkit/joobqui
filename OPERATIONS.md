# Operations runbook

What to back up, what to do when something is lost, which secrets can be rotated and with what effect, how long data is kept, how to run several instances and scrape metrics, and what to do about a leaked API token, a lost phone or an identity provider that is down. Every statement below was checked against the code at the time of writing; where it was not (it needs a running system), it says so.

## Processes

| Process | Command | What it does |
|---|---|---|
| Web | `./joobqui` | The console's API and static files, the live stream, the alert rules and notifications, the retention tasks. Applies migrations at start. It does not run job workers or fire schedules. |
| Queue worker | `./joobqui --worker` | JoobQ's queue workers and the schedule runner (`schedulers:` in the YAML). It serves no HTTP and does not run migrations or the start-up checks (so start a web process, or any command-line task, first on a new database). I read this from the code (JoobQ's `forge` ends in `sleep`); I have not run it. |
| Workflow worker | `bin/joobqui-demo-worker` (a demo) or your own | Runs joobq-pro workflows; not in the Docker image. |
| Command-line task | `./joobqui accounts:create …` | Runs one task instead of the server (below). |

`fly.toml` defines only the `web` process, so on Fly nothing runs jobs or fires schedules unless you add a worker process (`worker = './joobqui --worker'`) or run workers elsewhere against the same Redis.

## What lives where

**PostgreSQL** (`DATABASE_URL`) holds the records that must survive:

| Table | Holds |
|---|---|
| `accounts` | email, username, bcrypt password hash, role, active and email-confirmed flags, the single sign-on link (`oidc_issuer`, `oidc_subject`), the sealed two-factor secret and flag |
| `mfa_recovery_codes` | one row per recovery code: only its hash, and when it was used |
| `tokens` | API tokens an admin created: only the SHA-256 hash, name, role, who made them, expiry, revocation |
| `audit_events` | the audit trail (append-only; only retention removes rows) |
| `notification_channels` | alert channels; webhook URLs and keys are sealed (AES-256-GCM) with `JOOBQUI_SECRETS_KEY` |
| `joobqui_migrations` | which migrations ran (version, name, time) |

**Redis** (`REDIS_HOST`, `REDIS_PORT`) holds working state. Nothing in it is the only copy of an account, a token, or the audit trail:

| Keys | Holds |
|---|---|
| `joobq:queue:*`, `joobq:delayed_jobs`, `joobq:processing*`, `joobq:retry_lock:*` | queued, delayed and running jobs (JoobQ) |
| `joobq:dead_letter`, `joobq:dead_letter:counts` | dead letters and their per-queue counts |
| `joobq:stats:*`, `joobq:events*`, `joobq:workers`, `joobq:worker:*`, `joobq:recent_errors`, `joobq:error_*` | counters, the event stream, the worker registry |
| `joobq_pro:wf:*` | workflows: definitions, history, indexes, timers |
| `joobqui:schedules:*` | schedule state: paused flags, last runs, tick claims, run-now limits |
| `joobqui:revoked:*`, `joobqui:sessions-ended:*` | session revocations (sign-outs, and "this account's sessions ended at time T") |
| `joobqui:throttle:*`, `joobqui:audit-rate:*` | sign-in and audit rate limits |
| `joobqui:invites:*`, `joobqui:account-tokens:*` | sign-up invite codes; password-reset and email-confirmation tokens (hashes) |
| `joobqui:alerts:rules`, `joobqui:alerts:notified:*`, `joobqui:alerts:test:*` | alert rules, notification de-duplication (120 s), the pacing of channel tests |
| `joobqui:lease:alerts`, `joobqui:lease:retention`, `joobqui:retention:lease` | leader leases (below) and the lease of the dead-letter retention task |
| `joobqui:mfa:challenge:*`, `joobqui:oidc:state:*` | a sign-in waiting for its second factor (5 minutes); a single sign-on flow in progress (10 minutes) |

Sessions themselves are not stored on the server: they are encrypted, signed cookies (`Session::CookieStore`). Only their revocations are in Redis.

## Backup and restore

**Postgres.** Use `pg_dump` (or your provider's snapshots and point-in-time recovery):

    pg_dump --format=custom --file=joobqui-$(date +%F).dump "$DATABASE_URL"
    pg_restore --clean --if-exists --dbname="$DATABASE_URL" joobqui-2026-10-23.dump

Take the dump with the application running; nothing needs to stop. After a restore, start the application: it creates missing tables and runs pending migrations at startup (`JoobQUI.migrate!`; see "Migrations"). Restoring an old dump brings back accounts, roles and tokens as they were then: re-check who is an admin, and revoke tokens that were revoked after the dump was taken.

**Redis.** The application does not configure persistence; that is the Redis server's setting. For anything you do not want to lose, enable AOF (`appendonly yes`) or RDB snapshots, or use a managed Redis with persistence, and copy the `dump.rdb` / AOF files for backup. Restore by stopping Redis, putting the files back and starting it. Whether your Redis persists is something to check on your deployment; this repository does not show it.

Back up together, from the same time if you can: a Postgres dump from a different time than the Redis snapshot is fine for the console (the two do not refer to each other), apart from revocations (below).

## Recovery after losing Redis

Redis comes back empty (a restart without persistence, a failover to a replica without data, a flush).

Lost, and not recoverable from this application:
- queued, delayed, retrying and running jobs, and the dead letters. Whoever enqueued the work must enqueue it again.
- workflow instances and their history (`joobq_pro:wf:*`).
- schedule state: pauses are forgotten (every schedule runs again), last-run times are gone.
- session revocations: a signed-out cookie works again until it expires (`JOOBQUI_SESSION_TTL_MINUTES`, one hour by default, at most 24 hours). Sessions of an account whose role was changed or that was deactivated are also checked against the database (`AccountStanding`, cached for 30 seconds), so those stay refused. An erased account is inactive, so it too stays refused. A plain sign-out is the case that comes back.
- sign-in and recovery throttle counts, unused sign-up invite codes (make new ones with `invites:create`), pending password-reset and email-confirmation links (users ask again), people between a password and their second factor, or in the middle of a single sign-on (they start the sign-in again), alert rules (`joobqui:alerts:rules`; define them again), the live event stream history.

Rebuilt by itself:
- the schedules and their definitions (they come from JoobQ's configuration, not Redis), the worker registry (workers register again), counters and latency samples (start from zero), the leader leases (an instance takes them again within 30 seconds).
- workflow definitions are registered by the processes that call `register` when they start (I did not trace where the definition is persisted, so check that your workflows show up after the restart).

Steps: bring Redis back, restart the application instances and the workers (so they register again), check `/api/v1/capabilities` and the console's workers page, tell job owners what was lost, re-create alert rules and unpause schedules that were paused. Accounts, tokens, the audit trail and notification channels are in Postgres and are untouched.

## Losing Postgres

Restore the last dump (above). Everything after the dump is gone: accounts created since, token revocations since, audit rows since. Redis state is unaffected. Do not run the application against an empty database in the meantime unless you mean to create the first account again (`accounts:create` makes an admin if the table is empty).

## Rotating secrets

**`SESSION_SECRET`** signs and encrypts the session cookies. After changing it and restarting every instance, existing cookies no longer verify, so every user must sign in again; I did not run this to observe it, but a cookie made under another secret cannot be valid. Nothing else in the database depends on it except: if `JOOBQUI_SECRETS_KEY` is not set, notification channel secrets and two-factor secrets are sealed with `SESSION_SECRET` (the application logs a warning at start), and rotating it makes them unreadable (below). Set `JOOBQUI_SECRETS_KEY` first, so that rotating `SESSION_SECRET` is routine. In production the secret must be at least the minimum length and not a repeated character (checked at start).

**`JOOBQUI_SECRETS_KEY`** seals the webhook URLs and keys of notification channels **and the two-factor secrets** of accounts. There is no re-encryption tool. Changing it makes every stored URL, key and second-factor secret unreadable:
- channels stay in the list, the application logs "its sealed ... cannot be opened with the current key" for each, they read as missing and fail to send until an admin enters the URL and key again in the console (each save seals with the new key);
- every account with a second factor can no longer prove it (the sign-in answers `503`: "The second factor cannot be read; ask an admin to reset it"), so each of them needs `accounts:mfa:reset EMAIL` (or an admin's Reset 2FA on the Access page) and enrols again. Recovery codes are hashes and do not depend on the key, but a person who cannot pass the code step cannot reach the point of using one.

If you only want to *add* the variable for the first time while it was falling back to `SESSION_SECRET`, the same applies: existing values were sealed with the session secret and are unreadable under the new key. So set `JOOBQUI_SECRETS_KEY` before anyone enrols and before the first channel is saved; in production the second factor cannot be turned on without it (`503 secrets_key_required`). Back the key up with the database dumps: without it the sealed columns are noise.

**`JOOBQUI_PAYLOAD_KEY`** (optional, field-level job encryption, see `JoobQUI::Crypto::Fields`) is a list of `id:key` entries. To rotate: put the new entry first (it seals; all entries open), deploy to every enqueuer and worker, wait until no job sealed with the old key can be left (queues, retries, dead letters), then remove the old entry. A value whose key is gone fails to open and its job fails. Only job classes that declare sealed properties are affected.

**`JOOBQUI_OIDC_CLIENT_SECRET`**, **`SMTP_PASSWORD`**, **`REDIS_PASS`** and **`DATABASE_URL`**'s password are read at start: change them at the provider, set the new value, restart every instance. Nothing is stored encrypted under them. Changing `REDIS_PASS` needs the workers restarted too.

**API tokens** are not secrets of the server: rotate one by creating a new token in the console, switching the script over, and revoking the old one. Tokens from `JOOBQUI_API_TOKENS` are changed by editing the variable and restarting.

## Retention: what is kept and for how long

| Data | Setting | Default |
|---|---|---|
| Audit events | `JOOBQUI_AUDIT_RETENTION_DAYS` (whole days, 1 or more; anything else is logged and 365 is used) | 365 days. Removed at start and then daily; the removal is itself recorded as `audit.purge`. |
| Dead letters | `JOOBQUI_DLQ_RETENTION_DAYS` (whole days, 1 to 36500; unset or `0` keeps them for ever; anything else is logged and retention stays off) | kept for ever |
| Retention task pacing | `JOOBQUI_RETENTION_BATCH` (1 to 5000), `JOOBQUI_RETENTION_INTERVAL_MINUTES` (1 to 1440) | 500, 60 |
| Sessions | `JOOBQUI_SESSION_TTL_MINUTES` (5 to 1440, counted from sign-in; there is no idle timeout) | 60 |
| Password-reset and email-confirmation links | none | 30 minutes and 24 hours; used once |
| Sign-in challenge (password right, code pending) | none | 5 minutes |
| Finished workflow history | none | kept: `JoobQPro::Workflows::Store` has no delete or expiry, so this application cannot purge it safely. It needs a purge in the store itself. |

The dead-letter task runs in every instance but takes a lease in Redis (`joobqui:retention:lease`), so one instance purges per interval. Each pass removes at most 20 batches (10,000 entries at the default size), oldest first, and records one `dlq.retention` audit event with the count when it removed anything. Entries are measured by the time they were dead-lettered.

Closed accounts: `accounts:erase EMAIL --yes` (CLI) or `POST /api/v1/users/:id/erase` (admin) deactivates the account, ends its sessions, revokes the tokens it made and replaces its email and username with `erased-<id>@invalid`. The row and the audit trail stay; audit actor and target text equal to the old email or username is rewritten in the same transaction (the username only where the row is about an account or a sign-in; an address inside a row's free-text detail is not found). It cannot be undone, and it refuses the last active admin (and, over the API, your own account). `GET /api/v1/users/:id/export` (admin) returns the account row without the password hash and up to 5000 of the audit events that name it as JSON; reading it is audited as `user.export`. Neither covers copies in backups: restoring an old dump brings the person back, so erase again after a restore if the erasure matters.

## Incident checklist: a suspected API token leak

1. Find the token. Console: Access, tokens (or `GET /api/v1/tokens`): the name, who made it, when it was last used. A token from `JOOBQUI_API_TOKENS` is not listed there; see step 3.
2. Revoke it now: `DELETE /api/v1/tokens/:id` or the revoke action in the console. Revocation is checked on every request (the token is looked up in the database each time), so it takes effect at once. It is recorded as `token.revoke`.
3. If it came from `JOOBQUI_API_TOKENS`: remove its hash from the variable and restart every instance. A token read from the environment cannot be revoked any other way, and only an admin token with `JOOBQUI_ALLOW_ENV_TOKEN_ADMIN=true` can change users or tokens.
4. Look at what it did: the audit trail (`GET /api/v1/audit`, or the console page) filtered by actor: `token:<name>` for a stored token, `token:` plus the first 8 characters of the hash for an environment token. Check `token.create`, `user.*`, and queue/dead-letter actions in the period since its last legitimate use. Safe (GET) requests are not in the audit trail, so reads of job payloads cannot be seen there.
5. If the token was an admin or the leak may include the account that made it: the tokens an account made are revoked when the account is demoted or deactivated (`user.role`, `user.deactivate`); deactivate the account (Access, or `PUT /api/v1/users/:id {"active": false}`: it ends its sessions and revokes the tokens it made), or have its password reset ("Forgot password" ends its sessions everywhere; there is no other way to change a password yet). A stored token whose owner must have a second factor does not work until the owner has enrolled one.
6. Assume job payloads were readable: the console masks values whose keys look like secrets and shows sealed fields as `[encrypted]`, but anything else in a payload was visible to the token's role. Rotate credentials that appear in payloads.
7. Create a replacement token, hand it over through a safe channel, and note the incident (the audit trail already holds the revocation).
8. If sessions may be affected (the leak came with the session secret): rotate `SESSION_SECRET` (above).

## Other incidents

**A person lost their phone (or their recovery codes).** An admin removes the second factor: Access, Reset 2FA (`POST /api/v1/users/:id/mfa/reset`), or on the machine `./joobqui accounts:mfa:reset EMAIL`. Both end the account's sessions and are audited as `mfa.reset` (a critical action: the intent row is written first, and the reset does not happen if it cannot be). A role in `JOOBQUI_MFA_REQUIRED_ROLES` enrols again at the next sign-in. If a code is simply refused, check the phone's clock: codes are good for the current 30-second step and one either side.

**Locked out of every admin account.** The command line does not need a session: `./joobqui accounts:role EMAIL admin` (ends that account's sessions), `./joobqui accounts:mfa:reset EMAIL`, or `./joobqui accounts:create EMAIL USERNAME --role admin` (with `JOOBQUI_ACCOUNT_PASSWORD` or a terminal). Each writes audit rows with the actor `cli:<operating system user>`; if the audit log cannot be written, `accounts:role`, `accounts:erase` and `accounts:mfa:reset` refuse and change nothing.

**The identity provider is down (single sign-on).** The sign-in page shows "Sign in with …" and a failed attempt returns to it with a message (`sso_error=unavailable`); the provider's discovery document and keys are cached for an hour and an old copy is used for up to a day, so a short outage often goes unnoticed. With `JOOBQUI_OIDC_ONLY=true` only admins can use their passwords meanwhile; with it off everyone can. Do not switch single sign-on off by removing `JOOBQUI_OIDC_ISSUER` without a plan: accounts made through it have a password nobody knows, so they can only come back through "Forgot password" (needs mail) or an admin's reset. A person's role at the provider is re-read at each sign-in and overrides a role set here.

**A person's data has to be erased (data subject request).** `./joobqui accounts:erase EMAIL --yes` or `POST /api/v1/users/:id/erase`; `GET /api/v1/users/:id/export` first if they asked for a copy. Backups still hold them (see "Retention").

## Migrations

Tables are created when the web process (or any command-line task) starts: `JOOBQ_DB.build` runs `CREATE TABLE IF NOT EXISTS` for the tables in `src/config/database.cr`, which never alters a table that exists. Changes to existing tables are migrations: files in `src/migrations/` named `<YYYYMMDDNNNNNN>_<what>.cr` that call `JoobQUI::Migrations.register(version, name, [sql, …])` (the version is the leading number as an `Int64`, e.g. `20261023014001_i64`). Pending ones run at start, in version order, in one transaction under a PostgreSQL advisory lock, so two instances starting together cannot both run them and a failing one is rolled back with the rest (and stops the start: read the error, fix it, start again). Applied versions are in `joobqui_migrations`. To add one: a new file with a version later than every existing one, idempotent SQL (`ADD COLUMN IF NOT EXISTS`, `CREATE INDEX IF NOT EXISTS`), the same column added to `src/config/database.cr` so new installs get it, and a spec in the style of `spec/services/migrations_spec.cr`. Never edit one that has shipped. There is no down migration: rolling back means restoring a dump. Queue workers (`--worker`) do not migrate.

Existing migrations: `add_role_to_accounts` (old accounts become operators, the oldest an admin), `create_audit_events`, `create_tokens`, `tokens_creator_and_unique_names` (renames later tokens whose names collide ignoring case, then adds the unique index), `add_email_verified_to_accounts`, `create_notification_channels`, `add_oidc_to_accounts`, `add_mfa_to_accounts` (also `mfa_recovery_codes`).

## Several instances and leader leases

Instances of the web process share what matters through PostgreSQL and Redis (the list is under "Several instances" in `frontend/docs/api-contract.md`). Two jobs must run on one instance only, so each instance asks Redis for a lease (`SET NX PX`, 30 seconds, renewed every 10; the value is a random owner, so only the holder can extend or release it):

| Lease | The holder does |
|---|---|
| `joobqui:lease:alerts` | sends alert notifications (every instance evaluates the rules and raises its own alerts, but only the holder sends) |
| `joobqui:lease:retention` | purges the audit log (once a day) |
| `joobqui:retention:lease` | purges dead letters (taken for each pass, 5 minutes) |

A holder that cannot reach Redis stops acting as leader no later than its lease can have passed to another instance; one that dies is replaced within 30 seconds. Nothing releases a lease on shutdown, so a restarted single instance may wait for its old lease to expire (up to 30 seconds) before it sends again. `JOOBQUI_ALERT_NOTIFICATIONS=off` keeps an instance from taking part. What stays per instance: alert state (what is firing, who acknowledged it: an acknowledgement sent to another instance answers `404`), the telemetry history and the request metrics; if that matters, send console traffic to one instance. Behind a proxy set `JOOBQUI_CLIENT_IP_HEADER`, or the rate limits count the proxy as one client.

Redis: version 5 or newer (the throttles are Lua scripts that read the clock with `TIME` and write), a `noeviction` or `volatile-*` policy (so a session revocation is not evicted), one host or a unix socket. Not supported: Sentinel and Cluster. TLS (`REDIS_TLS`, `rediss://`) verifies the certificate chain but not the server name (the Redis client library does not pass it to the handshake); point `REDIS_CA_FILE` at a CA that signs only your Redis if that matters, and `REDIS_TLS_VERIFY=false` is logged as "NOT verified". A URL that names only a host, port and password is not applied to JoobQ's own store (see `.env.example`): set `REDIS_HOST`/`REDIS_PORT`/`REDIS_PASS` as well.

## Metrics and what to watch

`GET /metrics` (Prometheus text) needs a viewer token or session. Make a token with the viewer role on the Access page (or `HASH:viewer` in `JOOBQUI_API_TOKENS`) and give it to Prometheus as a bearer credential (`authorization: {type: Bearer, credentials: …}`; a full example is in `frontend/docs/api-contract.md`). Scrape every instance. Useful signals: `joobqui_queue_size` and `joobqui_queue_dead` growing, `joobqui_workers_registered` at 0 (no worker is alive), `joobqui_leader{role="alerts"}` summing to 0 or to more than 1 across instances for longer than a minute, `joobqui_api_requests_total{status_class="5xx"}`, `joobqui_metrics_truncated` at 1 (more than 200 queues). The Alerts page evaluates the metrics the workers publish; channels (email, Slack, PagerDuty, webhook) notify on them.

Webhook channels: https only; the address is resolved first and refused if it is private, loopback, link-local, carrier-grade NAT, multicast or reserved (IPv4 or IPv6, including IPv4 inside IPv6); the connection goes to the address that was checked, and redirects are not followed. `JOOBQUI_ALLOW_PRIVATE_WEBHOOKS=true` lifts that, for development only. Each send is tried three times (pauses of 1 and 5 seconds); a destination that is down longer loses that notification (the alert stays on the Alerts page). Deliveries carry `X-JoobQUI-Delivery` and, with a secret, `X-JoobQUI-Timestamp` and `X-JoobQUI-Signature` (HMAC-SHA-256 of `<timestamp>.<body>`). A channel can be tested once every 5 seconds. Email channels need SMTP (below).

Mail (password reset, email confirmation, email channels) is sent only when `SMTP_HOST` is set to something other than `smtp.example.com`, `SMTP_USERNAME` is not empty and (for the links) `JOOBQUI_PUBLIC_URL` is set. STARTTLS is the only mode, so a relay with no login is not usable. Without it a reset request is accepted and the log says nothing was sent.

## Deployment state

- **Dockerfile.** Three stages: Node 22 generates the console (`NUXT_APP_BASE_URL=/ui/ NUXT_PUBLIC_MOCK_MODE=false`), `crystallang/crystal:1.22.0-alpine` builds `joobqui` (`--release --static`; joobq-pro is private, so the BuildKit secret `github_token` is needed), and an Alpine image holds the binary, `public/`, `config/` and the console (`public/ui`). It runs `./joobqui` as root in `/root`, sets `TZ=America/New_York`, declares no port and no health check, and does **not** set `CRYSTAL_ENV`: without `CRYSTAL_ENV=production` the YAML is not loaded, the production start-up checks do not run and the session secret is not checked. The demo worker is not in it. A queue worker from this image: `./joobqui --worker`.
- **fly.toml.** App `joobqui`, region `ewr`, one `web` process, port 8080, `CRYSTAL_ENV=production`, `CRYSTAL_WORKERS=1`, `REDIS_HOST` an Upstash host, `JOOBQUI_CLIENT_IP_HEADER=Fly-Client-IP`, `force_https`, an HTTP check on `/joobq/health/check`, 1 GB shared CPU, `min_machines_running = 1`. Secrets (`SESSION_SECRET`, `DATABASE_URL`, `REDIS_PASS`, and whichever of `JOOBQUI_SECRETS_KEY`, `SMTP_*`, `JOOBQUI_PUBLIC_URL`, `JOOBQUI_OIDC_*` you use) go in `fly secrets set`, not the file. It sets no `JOOBQUI_PUBLIC_URL` or `SMTP_HOST`, so the production start-up warns that reset mails cannot be sent. There is no worker process (see "Processes"), and no `REDIS_TLS`: I have not checked whether that Upstash endpoint needs TLS.
- **Start-up checks** (`JoobQUI.boot_checks!`, production only): the server refuses to start when `JOOBQUI_REQUIRE_EMAIL_VERIFICATION` is on without `SMTP_HOST` and `JOOBQUI_PUBLIC_URL`, and (earlier, from `src/config/secret_check.cr`) when `SESSION_SECRET` is missing, shorter than 32 characters or one character repeated. In any environment it stops when `JOOBQUI_MFA_REQUIRED_ROLES` names something that is not a role, when `JOOBQUI_OIDC_ISSUER` is set without the client id, secret and `JOOBQUI_PUBLIC_URL` (or with a role map it cannot read), and when the Redis settings cannot work (an unreadable CA file, TLS asked for on a unix socket, a bad number). It warns, in production, when `JOOBQUI_CLIENT_IP_HEADER` is unset and when mail cannot be sent. With `CRYSTAL_ENV` unset it prints a warning if `FLY_APP_NAME` is set or `DATABASE_URL` is not local.

## Commands

    bin/joobqui accounts:create EMAIL USERNAME [--role ROLE]   # password from JOOBQUI_ACCOUNT_PASSWORD or asked for; the first account is an admin, later ones operators unless --role
    bin/joobqui accounts:role EMAIL ROLE                       # ends the account's sessions; refuses to demote the last active admin
    bin/joobqui accounts:erase EMAIL --yes                     # irreversible; refuses the last active admin; --yes is required
    bin/joobqui accounts:mfa:reset EMAIL                       # removes the second factor and ends the account's sessions
    bin/joobqui invites:create [DAYS] [--role ROLE]            # a one-use invite code, 1 to 365 days (7), for the role (viewer)

These run instead of the server, need `DATABASE_URL` and `SESSION_SECRET` (the application will not load without them) and Redis, apply the table creation and migrations first, and write audit rows with the actor `cli:<operating system user>` (from `USER` or `LOGNAME`). A mistyped `task:name` is refused with the usage and exit status 1.
