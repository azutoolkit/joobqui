# Operations runbook

What to back up, what to do when something is lost, which secrets can be rotated and with what effect, how long data is kept, and what to do about a leaked API token. Every statement below was checked against the code at the time of writing; where it was not (it needs a running system), it says so.

## What lives where

**PostgreSQL** (`DATABASE_URL`) holds the records that must survive:

| Table | Holds |
|---|---|
| `accounts` | email, username, bcrypt password hash, role, active flag |
| `tokens` | API tokens an admin created: only the SHA-256 hash, name, role, who made them, expiry, revocation |
| `audit_events` | the audit trail (append-only; only retention removes rows) |
| `notification_channels` | alert channels; webhook URLs and keys are sealed (AES-256-GCM) with `JOOBQUI_SECRETS_KEY` |
| `joobqui_migrations` | which migrations ran |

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
| `joobqui:alerts:rules`, `joobqui:alerts:*` | alert rules and notification de-duplication |
| `joobqui:retention:lease` | the lease of the retention task |

Sessions themselves are not stored on the server: they are encrypted, signed cookies (`Session::CookieStore`). Only their revocations are in Redis.

## Backup and restore

**Postgres.** Use `pg_dump` (or your provider's snapshots and point-in-time recovery):

    pg_dump --format=custom --file=joobqui-$(date +%F).dump "$DATABASE_URL"
    pg_restore --clean --if-exists --dbname="$DATABASE_URL" joobqui-2026-10-23.dump

Take the dump with the application running; nothing needs to stop. After a restore, start the application: it creates missing tables and runs pending migrations at startup (`JoobQUI.migrate!`). Restoring an old dump brings back accounts, roles and tokens as they were then: re-check who is an admin, and revoke tokens that were revoked after the dump was taken.

**Redis.** The application does not configure persistence; that is the Redis server's setting. For anything you do not want to lose, enable AOF (`appendonly yes`) or RDB snapshots, or use a managed Redis with persistence, and copy the `dump.rdb` / AOF files for backup. Restore by stopping Redis, putting the files back and starting it. Whether your Redis persists is something to check on your deployment; this repository does not show it.

Back up together, from the same time if you can: a Postgres dump from a different time than the Redis snapshot is fine for the console (the two do not refer to each other), apart from revocations (below).

## Recovery after losing Redis

Redis comes back empty (a restart without persistence, a failover to a replica without data, a flush).

Lost, and not recoverable from this application:
- queued, delayed, retrying and running jobs, and the dead letters. Whoever enqueued the work must enqueue it again.
- workflow instances and their history (`joobq_pro:wf:*`).
- schedule state: pauses are forgotten (every schedule runs again), last-run times are gone.
- session revocations: a signed-out cookie works again until it expires (`JOOBQUI_SESSION_TTL_MINUTES`, one hour by default, at most 24 hours). Sessions of an account whose role was changed or that was deactivated are also checked against the database (`AccountStanding`, cached for 30 seconds), so those stay refused. An erased account is inactive, so it too stays refused. A plain sign-out is the case that comes back.
- sign-in throttle counts, unused sign-up invite codes (make new ones with `invites:create`), pending password-reset and email-confirmation links (users ask again), alert rules (`joobqui:alerts:rules`; define them again), the live event stream history.

Rebuilt by itself:
- the schedules and their definitions (they come from JoobQ's configuration, not Redis), the worker registry (workers register again), counters and latency samples (start from zero), the retention lease.
- workflow definitions are registered by the processes that call `register` when they start (I did not trace where the definition is persisted, so check that your workflows show up after the restart).

Steps: bring Redis back, restart the application instances and the workers (so they register again), check `/api/v1/capabilities` and the console's workers page, tell job owners what was lost, re-create alert rules and unpause schedules that were paused. Accounts, tokens, the audit trail and notification channels are in Postgres and are untouched.

## Losing Postgres

Restore the last dump (above). Everything after the dump is gone: accounts created since, token revocations since, audit rows since. Redis state is unaffected. Do not run the application against an empty database in the meantime unless you mean to create the first account again (`accounts:create` makes an admin if the table is empty).

## Rotating secrets

**`SESSION_SECRET`** signs and encrypts the session cookies. After changing it and restarting every instance, existing cookies no longer verify, so every user must sign in again; I did not run this to observe it, but a cookie made under another secret cannot be valid. Nothing else in the database depends on it except: if `JOOBQUI_SECRETS_KEY` is not set, notification channel secrets are sealed with `SESSION_SECRET` (the application logs a warning at start), and rotating it makes them unreadable (below). Set `JOOBQUI_SECRETS_KEY` first, so that rotating `SESSION_SECRET` is routine. In production the secret must be at least the minimum length and not a repeated character (checked at start).

**`JOOBQUI_SECRETS_KEY`** seals the webhook URLs and keys of notification channels. There is no re-encryption tool. Changing it makes every stored URL and key unreadable: the channels stay in the list, the application logs "its sealed ... cannot be opened with the current key" for each, they read as missing and fail to send until an admin enters the URL and key again in the console. To rotate: change the key, restart, then re-enter the secrets of every channel (each save seals with the new key). If you only want to *add* the variable for the first time while it was falling back to `SESSION_SECRET`, the same applies: existing values were sealed with the session secret, and are unreadable under the new key.

**`JOOBQUI_PAYLOAD_KEY`** (optional, field-level job encryption, see `JoobQUI::Crypto::Fields`) is a list of `id:key` entries. To rotate: put the new entry first (it seals; all entries open), deploy to every enqueuer and worker, wait until no job sealed with the old key can be left (queues, retries, dead letters), then remove the old entry. A value whose key is gone fails to open and its job fails. Only job classes that declare sealed properties are affected.

**API tokens** are not secrets of the server: rotate one by creating a new token in the console, switching the script over, and revoking the old one. Tokens from `JOOBQUI_API_TOKENS` are changed by editing the variable and restarting.

## Retention: what is kept and for how long

| Data | Setting | Default |
|---|---|---|
| Audit events | `JOOBQUI_AUDIT_RETENTION_DAYS` (whole days, 1 or more; anything else is logged and 365 is used) | 365 days. Removed at start and then daily; the removal is itself recorded as `audit.purge`. |
| Dead letters | `JOOBQUI_DLQ_RETENTION_DAYS` (whole days, 1 to 36500; unset or `0` keeps them for ever; anything else is logged and retention stays off) | kept for ever |
| Retention task pacing | `JOOBQUI_RETENTION_BATCH` (1 to 5000), `JOOBQUI_RETENTION_INTERVAL_MINUTES` (1 to 1440) | 500, 60 |
| Sessions | `JOOBQUI_SESSION_TTL_MINUTES` (5 to 1440) | 60 |
| Finished workflow history | none | kept: `JoobQPro::Workflows::Store` has no delete or expiry, so this application cannot purge it safely. It needs a purge in the store itself. |

The dead-letter task runs in every instance but takes a lease in Redis (`joobqui:retention:lease`), so one instance purges per interval. Each pass removes at most 20 batches (10,000 entries at the default size), oldest first, and records one `dlq.retention` audit event with the count when it removed anything. Entries are measured by the time they were dead-lettered.

Closed accounts: `accounts:erase EMAIL --yes` (CLI) or `POST /api/v1/users/:id/erase` (admin) deactivates the account, ends its sessions, revokes the tokens it made and replaces its email and username with `erased-<id>@invalid`. The row and the audit trail stay; audit actor and target text equal to the old email or username is rewritten in the same transaction (the username only where the row is about an account or a sign-in; an address inside a row's free-text detail is not found). It cannot be undone, and it refuses the last active admin (and, over the API, your own account). `GET /api/v1/users/:id/export` (admin) returns the account row without the password hash and up to 5000 of the audit events that name it as JSON; reading it is audited as `user.export`. Neither covers copies in backups: restoring an old dump brings the person back, so erase again after a restore if the erasure matters.

## Incident checklist: a suspected API token leak

1. Find the token. Console: Access, tokens (or `GET /api/v1/tokens`): the name, who made it, when it was last used. A token from `JOOBQUI_API_TOKENS` is not listed there; see step 3.
2. Revoke it now: `DELETE /api/v1/tokens/:id` or the revoke action in the console. Revocation is checked on every request (the token is looked up in the database each time), so it takes effect at once. It is recorded as `token.revoke`.
3. If it came from `JOOBQUI_API_TOKENS`: remove its hash from the variable and restart every instance. A token read from the environment cannot be revoked any other way, and only an admin token with `JOOBQUI_ALLOW_ENV_TOKEN_ADMIN=true` can change users or tokens.
4. Look at what it did: the audit trail (`GET /api/v1/audit`, or the console page) filtered by actor: `token:<name>` for a stored token, `token:` plus the first 8 characters of the hash for an environment token. Check `token.create`, `user.*`, and queue/dead-letter actions in the period since its last legitimate use. Safe (GET) requests are not in the audit trail, so reads of job payloads cannot be seen there.
5. If the token was an admin or the leak may include the account that made it: the tokens an account made are revoked when the account is demoted or deactivated (`user.role`, `user.deactivate`); change the password of the account (this ends its sessions everywhere) or deactivate it.
6. Assume job payloads were readable: the console masks values whose keys look like secrets and shows sealed fields as `[encrypted]`, but anything else in a payload was visible to the token's role. Rotate credentials that appear in payloads.
7. Create a replacement token, hand it over through a safe channel, and note the incident (the audit trail already holds the revocation).
8. If sessions may be affected (the leak came with the session secret): rotate `SESSION_SECRET` (above).

## Commands

    bin/joobqui accounts:create EMAIL USERNAME [--role ROLE]
    bin/joobqui accounts:role EMAIL ROLE
    bin/joobqui accounts:erase EMAIL --yes
    bin/joobqui invites:create [DAYS] [--role ROLE]

These run instead of the server, need `DATABASE_URL` and Redis, and write audit rows with the actor `cli:<operating system user>`.
