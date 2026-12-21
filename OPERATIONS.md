# Operations runbook

> **For people who run a self-hosted server**: the published documentation is the place to look, at
> https://www.joobq.io/docs/ (source in `docs/site/`). It has two sections with the same four chapters:
> **Self-hosted server** (`docs/site/operate/`: deploy, scale, manage) and **Workers** (`docs/site/workers/`), with
> troubleshooting for both in `docs/site/troubleshooting/`. This file is the maintainers' runbook: it keeps the detail
> behind those pages, and the deploy of the public website (Render).


What to back up, what to do when something is lost, which secrets can be rotated and with what effect, how long data is kept, how to run several instances and scrape metrics, and what to do about a leaked API token, a lost phone or an identity provider that is down. Every statement below was checked against the code at the time of writing; where it was not (it needs a running system), it says so. `/joobq/*` (JoobQ's own REST API) is not served: every path under it answers `404`, except `GET` and `HEAD /joobq/health/check`, which is public. Everything an operator or a script needs is under `/api/v1`, with the same audit, roles and redaction.

## Processes

| Process | Command | What it does |
|---|---|---|
| Web | `./bin/joobqui-selfhosted` | The operator console's API and static files (`/ui/`), live stream, alert rules and notifications, retention tasks. Applies migrations at start. |
| Queue worker | `./bin/joobqui-selfhosted --worker` | JoobQ's queue workers and the schedule runner (`schedulers:` in the YAML). Serves no HTTP. |
| Workflow worker | `./bin/joobqui-selfhosted --demo-worker` (or your own) | Runs JoobQ Pro workflows and, unless built with `scheduler: false`, fires workflow schedules. |
| CLI | `./bin/joobqui-selfhosted accounts:create …` / `invites:create` / `doctor` / `migrate` | Runs one-off account, invite, migration or diagnostic tasks. |

Deploying a server from scratch (Compose with the bundled PostgreSQL and Redis, the setup page, first admin, first SDK worker) is [docs/how-to/deploy-self-hosted.md](docs/how-to/deploy-self-hosted.md); `deploy/selfhosted.compose.yml` (its only input is `POSTGRES_PASSWORD` in `deploy/.env`) and `deploy/selfhosted.env.example` (optional overrides only) are its files. The server needs no licence and makes no outbound call to JoobQ. Run `--worker` processes with the same `/data` volume and environment: they read the saved settings. A worker on another host needs neither: make a join token in Settings → Workers and start it with only `JOOBQUI_URL` and `JOOBQUI_JOIN_TOKEN` (or `_FILE`); it fetches the Redis connection and the payload keys from the server over HTTPS and follows them, and stops (drained, exit 1) within about a minute and a half of the token being revoked, longer if many workers share one address (see **Join workers** below). The token gives Redis and payload-key access: after revoking a leaked one, change the Redis password and the payload keys. SDK workers reach the server through `/api/v1/sdk` with `JOOBQUI_SDK_TOKEN`.


**Client address (every rate limit).** Behind a proxy, name the header that carries one address and that the proxy overwrites on every request: `JOOBQUI_CLIENT_IP_HEADER=Fly-Client-IP` on Fly, `CF-Connecting-IP` behind Cloudflare or Render, `X-Real-IP` behind nginx or Caddy that set it. A header that holds a list is believed only for `X-Forwarded-For`, and then the caller is the entry `JOOBQUI_TRUSTED_PROXIES` places from the right (default 1: the proxy appends the address it saw), never the first, which the caller writes. A server that can be reached without the proxy must leave the header unset, or callers choose their own address; a production start warns when it is unset or when the proxy count is not 1 to 10.

**Join workers** (`Api::Resources::WorkerJoin`, `GET /api/v1/worker-join/config`). Limits are per client address (`JOOBQUI_CLIENT_IP_HEADER` when set, else the socket peer; IPv6 counted per /64), shared by every instance through Redis: 20 refused tokens a minute (a working token is checked first and never refused by that count), and 300 lookups of well-formed tokens a minute, checked before PostgreSQL is asked. A worker asks once a minute and every 10 seconds while it confirms a change (three equal answers), so 300 a minute is room for some 50 workers confirming at once behind one address; over it the answer is `429` with `Retry-After` and the worker waits that long. Anything else sending from the workers' address (a broken worker, a scan through the same NAT) uses the same 300, so it can delay their refreshes and with them the moment a revoked token stops them. Over plain HTTP the bundle is refused (`403 https_required`) unless the socket's peer is on the server's own host and the request carries no `Forwarded`, `X-Forwarded-*` or client address header (a proxy on the same host forwards someone else). Behind a TLS proxy the server believes `X-Forwarded-Proto: https` (its first value) only when `JOOBQUI_CLIENT_IP_HEADER` is set, so that proxy must overwrite `X-Forwarded-Proto` on every request, never pass on a client's; `Forwarded` is never read. The bundle carries the server's Redis connection as it is: a join worker on another host needs a Redis reachable from there (the Compose file's bundled Redis is on an internal network and is not), protected by its own password and TLS (`rediss://`, `REDIS_TLS`) since it is then reachable over a network; set `REDIS_URL` or `REDIS_HOST` (and `REDIS_CA_FILE`, never sent) on the worker when it reaches Redis by another address.

**First start without configuration.** Started with no saved settings and no `DATABASE_URL`, the web process runs a setup wizard instead of the server (a Redis address in the environment, `REDIS_URL` or `REDIS_HOST`, is shown there as set; PostgreSQL is still asked for, since the accounts live there): it prints a one-time code in its log, the admin opens the server, enters the code and the public address, then Redis and PostgreSQL, tests the connections and chooses **Save and start**. The server saves them (with secrets it generates) encrypted in `JOOBQUI_DATA_DIR` (`/data` in the image; mount a volume there) and restarts into the server. Variables in the environment always win over what was saved. `JOOBQUI_SETUP=off` skips the wizard; the web process, `migrate` and the account tasks then stop with `DATABASE_URL is not set: ...` when there is no PostgreSQL (a `--worker` needs only Redis). A server configured by its environment (with `DATABASE_URL`) that has no `SESSION_SECRET` generates the secrets the wizard would at its first start and keeps them in the same file (`src/self_hosted.cr`, `Bootstrap.complete_secrets`); without a writable data directory it stops and says so. Run the wizard with one instance; the wizard page is plain HTTP, so open it through your TLS proxy or from a trusted network. Back up `/data` with the database: losing `joobqui.conf` (or its key, `joobqui.key` or `JOOBQUI_BOOTSTRAP_KEY`) loses the generated secrets, and with them second factors, notification channel secrets and sealed job payloads.


`fly.toml` defines two processes: `web` (`./joobqui`, the only one with the HTTP service and the health check) and `worker` (`./joobqui --worker`, queue jobs and the YAML schedules; a second, billed machine: `fly scale count web=1 worker=1`).

## What lives where

**PostgreSQL** (`DATABASE_URL`) holds the records that must survive:

| Table | Holds |
|---|---|
| `accounts` | email, username, bcrypt password hash, role (and `role_locked`: an admin set it by hand, so single sign-on stops changing it), active and email-confirmed flags, the single sign-on link (`oidc_issuer`, `oidc_subject`), the sealed two-factor secret and flag |
| `mfa_recovery_codes` | one row per recovery code: only its hash, and when it was used |
| `tokens` | API tokens an admin created: only the SHA-256 hash, name, role, who made them, expiry, revocation |
| `audit_events` | the audit trail (append-only; only retention removes rows) |
| `notification_channels` | alert channels; webhook URLs and keys are sealed (AES-256-GCM) with `JOOBQUI_SECRETS_KEY` |
| `settings` | settings an admin saved on the console's Settings page (name, value, who and when); secret values are sealed with `JOOBQUI_SECRETS_KEY` (binding `setting:<name>`). Read at every start before anything else (a variable in the environment wins); the connections and the public address are in the bootstrap file instead |
| `cql_schema_migrations` | CQL migration history (version, name, timestamps) |

The pool to PostgreSQL is bounded: `DATABASE_URL` gets `max_pool_size=20`, `max_idle_pool_size=10` (or the pool size when smaller), `initial_pool_size=0` (the first query connects, so the start waits for PostgreSQL) and `checkout_timeout=5` seconds unless its query string already sets them (a value in the URL wins). `JOOBQUI_DB_POOL_SIZE` (minimum 2, maximum 500), `JOOBQUI_DB_IDLE_POOL_SIZE` and `JOOBQUI_DB_CHECKOUT_TIMEOUT` (seconds) change the defaults. Size it for the instances you run: each holds up to that many connections, and the server's `max_connections` must cover all of them.

**Redis** (`REDIS_HOST`, `REDIS_PORT`) holds working state. Nothing in it is the only copy of an account, a token, or the audit trail:

| Keys | Holds |
|---|---|
| `joobq:v1:queue:<name>` (one list per queue), `joobq:v1:delayed_jobs`, `joobq:v1:processing:*`, `joobq:v1:retry_lock:*` | queued, delayed and running jobs (JoobQ; `JoobQ::Keys` names every key, 0.7 and earlier kept a queue's list under the bare queue name). A running job is in its process's own list, `joobq:v1:processing:<queue>:<owner>`, and `joobq:v1:processing-owners` holds the live owners' heartbeats; the shared `joobq:v1:processing:<queue>` is only left over from older workers |
| `joobq:v1:config:<name>`, `joobq:v1:paused:<name>` | a queue's settings and whether it is paused (not its jobs) |
| `joobq:v1:dead_letter`, `joobq:v1:dead_letter:counts` | dead letters and their per-queue counts |
| `joobq:v1:stats:*`, `joobq:v1:events*`, `joobq:v1:workers`, `joobq:v1:worker:*`, `joobq:v1:recent_errors`, `joobq:v1:error_*` | counters, the event stream, the worker registry |
| `joobq_pro:wf:*` | workflows: definitions, history, indexes, timers, search-attribute registry and indexes, workflow schedules and the scheduler lease (`joobq_pro:wf:sched:leader`) |
| `joobqui:workflow_retention` | when the last workflow pruning pass ran, how many runs it removed, the total, and with an archive how many runs were archived and how many the last pass left in place |
| `joobq_pro:wf:builds:*`, `joobq_pro:wf:builds:pinned:<set>` | worker build ids: registered builds and compatibility sets, retired builds, each workflow's default build, live workers per set, and the open runs pinned to each set |
| the archive directory (`JOOBQUI_WORKFLOW_ARCHIVE_DIR`) | not in Redis: one gzip JSON file per archived workflow run, `<aa>/<sha256 of the run id>.json.gz`, mode 0600 in directories 0700 |
| `joobqui:schedules:*` | schedule state: paused flags, last runs, tick claims, run-now limits |
| `joobqui:lease:*` | every leader lease (`alerts`, `retention`; 30 seconds, renewed every 10) |
| `joobqui:revoked:*`, `joobqui:sessions-ended:*` | session revocations (sign-outs, and "this account's sessions ended at time T") |
| `joobqui:throttle:*`, `joobqui:audit-rate:*` | sign-in and audit rate limits |
| `joobqui:invites:*`, `joobqui:account-tokens:*` | sign-up invite codes; password-reset and email-confirmation tokens (hashes) |
| `joobqui:alerts:rules`, `joobqui:alerts:notified:*`, `joobqui:alerts:test:*` | alert rules, notification de-duplication (120 s), the pacing of channel tests |
| `joobqui:lease:alerts`, `joobqui:lease:retention`, `joobqui:retention:lease` | leader leases (below) and the lease each dead-letter or workflow retention pass takes |
| `joobqui:mfa:challenge:*`, `joobqui:oidc:state:*` | a sign-in waiting for its second factor (5 minutes); a single sign-on flow in progress (10 minutes) |
| `joobqui:sdk:blueprints:<workflow>`, `joobqui:sdk:blueprint_defs:<workflow>` | SDK workflow blueprints (the newest 50 versions of each, by content hash) and which engine definition each version was compiled into |
| `joobqui:sdk:processing:<queue>`, `joobqui:sdk:processing:wf_activities:<task queue>` | the in-flight copy of every task an SDK worker holds, of a job and of an engine step. Outside `joobq:v1:processing:` on purpose: JoobQ's recovery never sees them, the gateway's sweeper recovers them from the lease record |
| `joobqui:sdk:lease:<token>`, `joobqui:sdk:leases`, `joobqui:sdk:active:<queue>` | SDK task leases: one record per lease (kept 10 minutes past its deadline, so the sweeper can still read it), the open leases by deadline (the sweeper queues a task again once its lease has passed), the number of active leases per queue (the desired concurrency is checked against it) |
| `joobqui:sdk:batch:<id>`, `joobqui:sdk:batch:<id>:members`, `joobqui:sdk:batch:<id>:outcomes` | Pro batches (`POST /api/v1/sdk/batches`): the record (counts, each callback's job document and whether it fired, `created_at`, `finished_at`), the member jids, each counted member's outcome (`completed` or `dead`). Kept at least 30 days after the creation and after the last outcome, longer when a member is due later; the only copy of the callbacks that have not fired |
| `joobqui:sdk:wf_context:<run id>` | the request context an SDK workflow run was started with, which every step of the run (and of its continued and child runs) sees (90 days) |
| `joobqui:sdk:declared_schedules` | schedules SDK code registered with `POST /api/v1/sdk/schedules` (one hash, by name) |
| `joobqui:queue_throttles`, `joobqui:sdk:throttle:<queue>` | throttles an operator set on a queue the JoobQ configuration does not define (the queues only SDK workers serve), and the gateway's current throttle slot per queue |
| `joobq_pro:rate_limit:v1:<key>` | the sliding windows of the Pro rate limit (`POST /api/v1/sdk/rate-limit`), each expiring after its period |
| `joobqui:sdk:notify:<queue>` | not a key: the pub/sub channel on which an instance that queued a task wakes the long polls of the other instances |
| `joobqui:worker_join:refused:<token id>` | a known worker join token that was refused was audited in the last hour (`worker_join.refused` is written at most hourly per token) |
| `joobqui:settings:version` | the counter a settings save increments (every web instance reloads the live settings when it changes) |

Sessions themselves are not stored on the server: they are encrypted, signed cookies (`Session::CookieStore`). Only their revocations are in Redis.

## Backup and restore

**The data volume (`/data`, `JOOBQUI_DATA_DIR`).** It holds `joobqui.conf`, the bootstrap file the setup page and the Settings page write (encrypted: the connections, the public address and the secrets the server generated: `SESSION_SECRET`, `JOOBQUI_SECRETS_KEY`, `JOOBQUI_PAYLOAD_KEYS`), and `joobqui.key`, its key, unless `JOOBQUI_BOOTSTRAP_KEY` is set. Back the directory up with the database, at the same time; if you keep `JOOBQUI_BOOTSTRAP_KEY` outside, back it up separately (the file is useless without it). Restore both together, with the server stopped. Without the key the server stops at start (`... exists but its key is missing` or `... cannot be opened with this key`); if the key cannot be found, empty the directory and run the setup page again: the generated secrets are new, so everyone signs in again and the sealed channel secrets, settings secrets and two-factor secrets saved before cannot be opened (re-enter them; reset the second factors). Jobs sealed with the lost payload key cannot be run (they go to the dead letters).

**Postgres.** Use `pg_dump` (or your provider's snapshots and point-in-time recovery):

    pg_dump --format=custom --file=joobqui-$(date +%F).dump "$DATABASE_URL"
    pg_restore --clean --if-exists --dbname="$DATABASE_URL" joobqui-2026-10-23.dump

Take the dump with the application running; nothing needs to stop. After a restore, start the application: it creates missing tables and runs pending migrations at startup (`JoobQUI.migrate!`; see "Migrations"). Restoring an old dump brings back accounts, roles and tokens as they were then: re-check who is an admin, revoke tokens that were revoked after the dump was taken, and erase again (`accounts:erase`) the accounts erased after it.

**Redis.** The application does not configure persistence; that is the Redis server's setting. For anything you do not want to lose, enable AOF (`appendonly yes`) or RDB snapshots, or use a managed Redis with persistence, and copy the `dump.rdb` / AOF files for backup. Restore by stopping Redis, putting the files back and starting it. Whether your Redis persists is something to check on your deployment; this repository does not show it.

**The workflow archive is per instance.** `JOOBQUI_WORKFLOW_ARCHIVE_DIR` is a directory on the disk of the instance that runs the workflow retention pass, and any instance can win the retention lease. On Fly a volume belongs to one machine, so with several machines each one archives into its own volume and `/workflow-archive` on a machine shows only that machine's files. For a complete archive run retention on one instance only (give the others no `JOOBQUI_WORKFLOW_RETENTION_DAYS`) or mount shared storage. As a guard, once any instance has run a workflow pass with an archive, an instance **without** one skips the pass (no deletion, an error in the log, a `workflow.retention` audit row with outcome `failure`, `joobqui_workflow_retention_skipped_total`), so a rolling deploy or a missing variable cannot delete runs unarchived. To switch archiving off on purpose, delete the Redis key `joobqui:workflow_archive_configured`.

**The workflow archive** (`JOOBQUI_WORKFLOW_ARCHIVE_DIR`) is a directory of files, outside Redis and Postgres: put it on a persistent volume and back it up with them (copy the directory; a file is complete or absent, never half written). It is the only copy of a run once retention has deleted that run from Redis.

Back up together, from the same time if you can: a Postgres dump from a different time than the Redis snapshot is fine for the console (the two do not refer to each other), apart from revocations (below).

## Recovery after losing Redis

Redis comes back empty (a restart without persistence, a failover to a replica without data, a flush).

Lost, and not recoverable from this application:
- queued, delayed, retrying and running jobs, and the dead letters. Whoever enqueued the work must enqueue it again.
- workflow instances and their history (`joobq_pro:wf:*`).
- schedule state: pauses are forgotten (every schedule runs again), last-run times are gone.
- session revocations: a signed-out cookie works again until it expires (`JOOBQUI_SESSION_TTL_MINUTES`, one hour by default, at most 24 hours). Sessions of an account whose role was changed or that was deactivated are also checked against the database (`AccountStanding`, cached for 30 seconds), so those stay refused. An erased account is inactive, so it too stays refused. A plain sign-out is the case that comes back.
- Pro batches (`joobqui:sdk:batch:*`): their members were jobs in Redis and are lost with them, and so are the records, so
  no callback that had not fired will fire. The producer creates the batch again.
- throttles set on SDK-only queues in the console (`joobqui:queue_throttles`): set them again. The SDK task leases and
  the request contexts of SDK workflow runs go with the jobs and runs they belonged to.
- sign-in and recovery throttle counts, unused sign-up invite codes (make new ones with `invites:create`), pending password-reset and email-confirmation links (users ask again), people between a password and their second factor, or in the middle of a single sign-on (they start the sign-in again), alert rules (`joobqui:alerts:rules`; define them again), the live event stream history.

Rebuilt by itself:
- the schedules and their definitions (they come from JoobQ's configuration, not Redis), the worker registry (workers register again), counters and latency samples (start from zero), the leader leases (an instance takes them again within 30 seconds).
- SDK workflow blueprints: every SDK worker registers its workflows' blueprints again when it starts (before it shows up on the workers page).
- schedules declared from SDK code (`joobqui:sdk:declared_schedules`), once that code registers them again (usually at
  its start).
- workflow definitions are registered by the processes that call `register` when they start (I did not trace where the definition is persisted, so check that your workflows show up after the restart).

Steps: bring Redis back, restart the application instances and the workers (so they register again), check `/api/v1/capabilities` and the console's workers page, tell job owners what was lost, re-create alert rules and unpause schedules that were paused. Accounts, tokens, the audit trail and notification channels are in Postgres and are untouched.

## Losing Postgres

Restore the last dump (above). Everything after the dump is gone: accounts created since, token revocations since, audit rows since. Redis state is unaffected. Do not run the application against an empty database in the meantime unless you mean to create the first account again (`accounts:create` makes an admin if the table is empty).

## Settings saved in the console

Every process reads the `settings` table at start (after the bootstrap file, with a plain connection to
`DATABASE_URL`; skipped until the first migration made the table) and fills each variable the environment leaves unset.
The environment always wins: a value there shows as locked in the console. A save increments the Redis key
`joobqui:settings:version`; every web instance polls it every 2 seconds and reloads the live settings (`SMTP_*`,
`JOOBQUI_CLIENT_IP_HEADER`, `JOOBQUI_TRUSTED_PROXIES`, `JOOBQUI_SDK_TOKEN`, `JOOBQUI_ALLOW_ENV_TOKEN_ADMIN`). Everything else waits for a restart:
each instance compares what is saved with what it started with and shows "Restart to apply" until it restarts.
`POST /api/v1/settings/restart` restarts only the instance that answers (graceful stop in the shutdown order, then the
process executes itself again); restart the others one at a time, or roll the deployment. To undo a bad saved value
without the console, delete its row (`DELETE FROM settings WHERE name = '...'`) or set the variable in the environment,
then restart. Connection changes are written to the bootstrap file under its lock, after a successful test. A saved
value that would stop the start (the console refuses those, but the environment can change under them) is skipped at
start with `ERROR: the setting NAME saved in the console was not applied ...: <effect>` (for example "single sign-on is OFF",
"email verification is OFF"), so the server comes up, the Settings page shows it in a banner, and an admin fixes it. If
email verification is left out while sign-up is open, sign-up is closed for that run; if single sign-on is left out while
JOOBQUI_OIDC_ONLY is on, passwords keep working for everyone and the log says so.
The routes need a console session made by signing in (no token). Re-authentication before these changes (a step-up) is
a possible follow-up.


## Rotating secrets

**The generated secrets.** A server set up with the setup page generated `SESSION_SECRET`, `JOOBQUI_SECRETS_KEY` and `JOOBQUI_PAYLOAD_KEYS` and keeps them in the bootstrap file; neither the console nor a command rotates them, and the file is not meant to be edited. To rotate one, set the variable in the environment of every process (it wins over the saved value) with the steps below for that secret, and keep it set: the environment value is the one in use from then on.

**`SESSION_SECRET`** signs and encrypts the session cookies. After changing it and restarting every instance, existing cookies no longer verify, so every user must sign in again; I did not run this to observe it, but a cookie made under another secret cannot be valid. Nothing else in the database depends on it except: if `JOOBQUI_SECRETS_KEY` is not set, notification channel secrets and two-factor secrets are sealed with `SESSION_SECRET` (the application logs a warning at start), and rotating it makes them unreadable (below). Set `JOOBQUI_SECRETS_KEY` first, so that rotating `SESSION_SECRET` is routine. In production the secret must be at least the minimum length and not a repeated character (checked at start).

**`JOOBQUI_SECRETS_KEY`** seals the webhook URLs and keys of notification channels **and the two-factor secrets** of accounts. There is no re-encryption tool. Changing it makes every stored URL, key and second-factor secret unreadable:
- channels stay in the list, the application logs "its sealed ... cannot be opened with the current key" for each, they read as missing and fail to send until an admin enters the URL and key again in the console (each save seals with the new key);
- every account with a second factor can no longer prove it (the sign-in answers `503`: "The second factor cannot be read; ask an admin to reset it"), so each of them needs `accounts:mfa:reset EMAIL` (or an admin's Reset 2FA on the Access page) and enrols again. Recovery codes are hashes and do not depend on the key, but a person who cannot pass the code step cannot reach the point of using one.

If you only want to *add* the variable for the first time while it was falling back to `SESSION_SECRET`, the same applies: existing values were sealed with the session secret and are unreadable under the new key. So set `JOOBQUI_SECRETS_KEY` before anyone enrols and before the first channel is saved; in production the second factor cannot be turned on without it (`503 secrets_key_required`). Back the key up with the database dumps: without it the sealed columns are noise.

**`JOOBQUI_PAYLOAD_KEYS`** (optional; `JOOBQUI_PAYLOAD_KEY` is the same format and still read, the list wins) holds the keys of the library's field-level job encryption (`encrypted_property`, JoobQ's `Encryption`; README, "Payload encryption"): comma separated `id:key` entries, the first one seals and all open, a key being 32 bytes as 64 hex digits or base64 (a bare key gets the id `default`). The values are handed to `JoobQ.config.payload_encryption` at start-up (`src/initializers/payload_keys.cr`), so every web and worker process needs the same list. Start-up checks: a malformed value stops any process with a line naming the variable (never the key); a **worker** whose queues run a job class with encrypted properties (the `sealed_email` queue, once enabled in `config/joobq.production.yml`) stops with an `ERROR` line when no key is set, instead of JoobQ's stack trace and a restart loop; the **web** process only logs a `WARNING` (it starts no queues, but enqueuing such a job, e.g. from a schedule, is refused). To rotate: put the new entry first, deploy to every enqueuer and worker, wait until no job sealed with the old key can be left (queues, retries, scheduled jobs, dead letters; a retried job is rewritten with the current key), then remove the old entry. A job whose key is gone is not run: it goes to the dead letters as itself (payload still sealed, shown as `[encrypted]`) with `Job payload could not be decrypted: <Class>.<field> was sealed with key "<id>", which is not configured`, and can be retried from the console once the key is back. A process with no key at all puts the job back on its queue and tries again every few seconds. **`JOOBQUI_ALLOW_PLAINTEXT_PAYLOADS`** (default off) decides whether a worker runs a job whose encrypted property is stored in plain text: off, such a job is dead-lettered without its payload, so someone who can write to Redis cannot slip an unsealed job past the encryption; turn it on only while draining jobs written before a property was encrypted. (The API and schedules may still enqueue plain values: they are sealed on the way in.)

**Moving from the old sealed fields.** Values sealed by the helper earlier versions of JoobQUI had (`JoobQUI::Crypto::Fields`, additional data `joobqui/payload/v1`) do not open with the library (`joobq/payload/v1`); the key variable and its format work unchanged, only the stored values differ. The old `SealedEmailJob` was not registered with any queue, so only a deployment that wired it up itself can hold such jobs, and there is no migration task: stop the enqueuers, let the workers drain the queues, retries and scheduled jobs of the class, and purge (or accept the loss of) its dead letters, which cannot be opened and cannot be retried. Then deploy the new version. Schedules that name `SealedEmailJob` keep their arguments in plain text in the schedule configuration: a schedule is not a place for secrets, whatever the job class does with them once enqueued.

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
| Finished workflow history | `JOOBQUI_WORKFLOW_RETENTION_DAYS` (whole days, 1 to 36500; unset or `0` keeps them; anything else is logged and nothing is deleted) | kept for ever. When set, runs that finished earlier than that are deleted with their history and search indexes (`Client#prune`); open runs never are. **Deleting cannot be undone**, and neither can the loss of a run's audit value: back up Redis first if you may need the history. |

**Archive.** With `JOOBQUI_WORKFLOW_ARCHIVE_DIR` set, the workflow pass writes each run to the archive and fsyncs it **before** deleting the run from Redis; if the write fails (disk full, the directory gone, a run over `JOOBQUI_WORKFLOW_ARCHIVE_MAX_BYTES` or 100,000 events) the run is left in Redis, the failure is logged, and `GET /api/v1/workflow-retention` shows it under `archive.failures` and `archive.recent_failures` (and `joobqui_workflow_archive_failures`). The count in `archive.failures` is the runs that are still in Redis and failed (as the last instance to run a pass saw them), so it falls when they are archived or deleted. A run that can never be archived is reported once and skipped for the life of the process, so it stays in Redis until someone deletes it by hand: raise `JOOBQUI_WORKFLOW_ARCHIVE_MAX_BYTES`, or accept its loss with an engine `retire(id, archive: false)`. The start stops, with the variable named, if the directory cannot be created or written. `JOOBQUI_WORKFLOW_ARCHIVE_MAX_RUNS` (default 50,000) drops the oldest files beyond it, so size it for how long you want the history: that is the archive's own, separate retention (there is no age-based purge setting). Unset, there is no archive and retention deletes runs as before; the engine logs one warning saying so.

By default archived histories are **redacted**: the values of secret-looking keys (`JobPayload::SECRET_KEYS`, by substring) and the secrets in error texts are masked in every event, and the stored state keeps no input, output, error, signal or search attribute. That is the masking the console applies, **not the removal of personal data**: names, addresses and other business values in a payload stay in the files. A redacted archive **cannot be replayed** (`POST /api/v1/workflow-archive/:id/replay` answers `409 archive_redacted`). `JOOBQUI_WORKFLOW_ARCHIVE_REDACT=false` (logged as a warning at start) keeps payloads as they were, which makes replay possible; every viewer of the console can then read what the archive kept (masked by secret-looking key, with payloads out of the final state but present in the events), and the files are as sensitive as Redis (a directory the start creates is 0700 and the files 0600; a directory that already exists is not changed, and a start-up warning says when it is readable by others; the API still masks what it returns). `JOOBQUI_WORKFLOW_ARCHIVE_MAX_BYTES` is capped at 64 MiB: reading a run holds it, decoded, in memory several times over (two reads or replays at once at most), and `JOOBQUI_WORKFLOW_ARCHIVE_MAX_RUNS` at 200,000, because trimming opens the header of every file every 100 writes. Several instances each keep their own directory (only the one holding the retention lease writes at a time); for a complete archive use one shared persistent volume or a single instance. Not done: archiving when a run closes, restoring an archived run into Redis, searching the archive, and `GET /workflows/:id` falling back to it.

The workflow pass uses the same task, interval, batch size and lease as the dead-letter one (one after the other, each under the lease), removes at most 20 batches of `JOOBQUI_RETENTION_BATCH` runs per pass, oldest first, and records `workflow.retention` (actor `system`) with the count when it removed any. Finished runs are measured by the time they finished. The engine's `Client#prune` deletes a run, or a continue-as-new chain whose last run is old enough, whole; in a chain still open it deletes the runs the chain has moved on from, but never the run a workflow schedule still follows (the schedule's overlap check depends on it). A backfill may not start earlier than the retention, since runs deleted since would be started again. The pass keeps its lease alive between batches, stops between batches at shutdown, and records what it deleted even if a batch fails. `GET /api/v1/workflow-retention` and `joobqui_workflow_pruned_total` show what happened.

The dead-letter task runs in every instance, every interval; each pass takes a lease in Redis (`joobqui:retention:lease`, 5 minutes at most, given back when the pass ends), so two passes never overlap, and a pass that follows another finds nothing left to remove (it is idempotent). Every instance therefore does a pass per interval, not one instance in all. Each pass removes at most 20 batches (10,000 entries at the default size), oldest first, and records one `dlq.retention` audit event with the count when it removed anything. Entries are measured by the time they were dead-lettered.

Closed accounts: `accounts:erase EMAIL --yes` (CLI) or `POST /api/v1/users/:id/erase` (admin) deactivates the account, ends its sessions, revokes the tokens it made and replaces its email and username with `erased-<id>@invalid`. The row and the audit trail stay; audit actor and target text equal to the old email or username is rewritten in the same transaction (the username only where the row is about an account or a sign-in; an address inside a row's free-text detail is not found). It cannot be undone, and it refuses the last active admin (and, over the API, your own account). `GET /api/v1/users/:id/export` (admin) returns the account row without the password hash and up to 5000 of the audit events that name it as JSON; reading it is audited as `user.export`. Neither covers copies in backups: restoring an old dump brings the person back, so erase again after a restore if the erasure matters.

## Audit streaming to a SIEM

Set `JOOBQUI_SIEM_URL` (https, no query string or fragment) and `JOOBQUI_SIEM_TOKEN` (sent as `Authorization: Bearer`) under Settings → Audit streaming; both apply within seconds. Every server can stream: `GET /api/v1/capabilities` always reports `siem_streaming: true`.

| Part | Behaviour |
|---|---|
| Who sends | One instance: the holder of `joobqui:lease:siem`. The others do nothing until it goes. |
| Format | `POST` of NDJSON (`application/x-ndjson`), at most 500 lines and 1 MiB per request. A line is the audit event (`id`, `at`, `actor`, `role`, `client`, `action`, `target`, `detail`, `outcome`, `request_id`) plus `time` (RFC 3339) and `source: "joobqui"`. Only a 2xx moves the cursor. |
| Cursor | `joobqui:siem:cursor` in Redis, `<destination fingerprint>:<event id>`. A first start, or a changed URL, begins at the newest event: history is not replayed. |
| Delivery | At least once. A crash or a lease change after the destination accepted a batch resends it: dedupe by `id`. |
| Settling | A row after an id gap is sent only once it is 10 s old (a lower id may still commit). Clock skew between instances can delay a row, not lose it. |
| Failures | Waits 1 s, doubling to 300 s, +-10 %. A refused URL, an untrusted certificate or a 4xx other than 408 and 429 waits 300 s. A success resets it. 5xx, 408, 429 and network errors are retried. |
| What is kept | `HGETALL joobqui:siem:stats`: `last_success_at`, `last_error` (exception class and HTTP status only), `last_error_at`. The log carries the same, never the URL, token or body. |
| Egress | The same egress rules as webhooks: https only, the host is resolved first and private, loopback and link-local addresses are refused, no redirects, 15 s per call. `JOOBQUI_ALLOW_PRIVATE_WEBHOOKS=true` (development) allows http and internal hosts. |

**Backlog.** `JOOBQUI_SIEM_MAX_BACKLOG` (default 100000, 1000 to 10 million, applied at restart) caps the unsent events. Above it the oldest unsent events are skipped, counted in `joobqui:siem:dropped` and logged as `SIEM backlog over the limit`. Only rows still in the audit log are counted: events already purged by retention, or trimmed from the Redis-only audit store (10 000 rows), were never sent and are not counted.

**Retention and erasure.** Retention wins: a row purged before it was sent is never sent. Erasing an account rewrites its rows in PostgreSQL only; events already sent are not recalled from the SIEM.

| You see | Check |
|---|---|
| Nothing arrives | URL and token are both set; `GET joobqui:lease:siem` has a holder; `joobqui:siem:stats` `last_error`. The first start sends only new events. |
| Events arrive twice | Expected after a crash or a lease change. Dedupe by `id`. |
| It stopped | `last_error` and `last_error_at`: `Refused` is a URL the server will not call (http, internal address), a 4xx is the destination's token or path; fix it, the next try is within 5 minutes. Check `joobqui:siem:dropped` for a backlog that overflowed. |

## Incident checklist: a suspected API token leak

1. Find the token. Console: Access, tokens (or `GET /api/v1/tokens`): the name, who made it, when it was last used. A token from `JOOBQUI_API_TOKENS` is not listed there; see step 3.
2. Revoke it now: `DELETE /api/v1/tokens/:id` or the revoke action in the console. Revocation is checked on every request (the token is looked up in the database each time), so it takes effect at once. It is recorded as `token.revoke`.
3. If it came from `JOOBQUI_API_TOKENS`: remove its hash from the variable and restart every instance. A token read from the environment cannot be revoked any other way, and only an admin token with `JOOBQUI_ALLOW_ENV_TOKEN_ADMIN=true` can change users or tokens.
4. Look at what it did: the audit trail (`GET /api/v1/audit`, or the console page) filtered by actor: `token:<name>` for a stored token, `token:` plus the first 8 characters of the hash for an environment token. Check `token.create`, `user.*`, and queue/dead-letter actions in the period since its last legitimate use. Safe (GET) requests are not in the audit trail, so reads of job payloads cannot be seen there.
5. If the token was an admin or the leak may include the account that made it: the tokens an account made are revoked when the account is demoted or deactivated (`user.role`, `user.deactivate`); deactivate the account (Access, or `PUT /api/v1/users/:id {"active": false}`: it ends its sessions and revokes the tokens it made), or have its password reset ("Forgot password" ends its sessions everywhere and revokes the tokens the account made, as do an admin's or the command line's removal of a second factor and the linking of the account to single sign-on). A stored token whose owner must have a second factor does not work until the owner has enrolled one.
6. Assume job payloads were readable: the console masks values whose keys look like secrets and shows sealed fields as `[encrypted]`, but anything else in a payload was visible to the token's role. Rotate credentials that appear in payloads.
7. Create a replacement token, hand it over through a safe channel, and note the incident (the audit trail already holds the revocation).
8. If sessions may be affected (the leak came with the session secret): rotate `SESSION_SECRET` (above).

## Other incidents

**Account management needs a session.** Creating or revoking tokens, changing, erasing or resetting users, and changing alert channels answer `403 session_required` to a stored API token, even an admin's; do them from the console (or with an admin environment token if `JOOBQUI_ALLOW_ENV_TOKEN_ADMIN=true`). Where `JOOBQUI_MFA_REQUIRED_ROLES` names a role, a token made by no account (an environment token) cannot be given that role (`403 mfa_owner_required`); create it from a signed-in account.

**A person lost their phone (or their recovery codes).** An admin removes the second factor: Access, Reset 2FA (`POST /api/v1/users/:id/mfa/reset`), or on the machine `./joobqui accounts:mfa:reset EMAIL`. Both end the account's sessions **and revoke the tokens it made** (the common security reset: a token has no second step of its own, so one made before the reset would keep working for whoever held it) and are audited as `mfa.reset` (a critical action: the intent row is written first, and the reset does not happen if it cannot be). A role in `JOOBQUI_MFA_REQUIRED_ROLES` enrols again at the next sign-in. If a code is simply refused, check the phone's clock: codes are good for the current 30-second step and one either side.

**Locked out of every admin account.** The command line does not need a session: `./joobqui accounts:role EMAIL admin` (ends that account's sessions), `./joobqui accounts:mfa:reset EMAIL`, or `./joobqui accounts:create EMAIL USERNAME --role admin` (with `JOOBQUI_ACCOUNT_PASSWORD` or a terminal). Each writes audit rows with the actor `cli:<operating system user>`; if the audit log cannot be written, `accounts:role`, `accounts:erase` and `accounts:mfa:reset` refuse and change nothing.

**The identity provider is down (single sign-on).** The sign-in page shows "Sign in with …" and a failed attempt returns to it with a message (`sso_error=unavailable`); the provider's discovery document and keys are cached for an hour and an old copy is used for up to a day, so a short outage often goes unnoticed. With `JOOBQUI_OIDC_ONLY=true` only admins can use their passwords meanwhile; with it off everyone can. Do not switch single sign-on off by removing `JOOBQUI_OIDC_ISSUER` without a plan: accounts made through it have a password nobody knows, so they can only come back through "Forgot password" (needs mail) or an admin's reset. A person's role at the provider is re-read at each sign-in, unless an admin set the role by hand (`PUT /users/:id`, which locks it: `accounts.role_locked`) or the ID token has no groups claim at all (then the role is never changed). Linking an existing account to the provider by email (`JOOBQUI_OIDC_LINK_BY_EMAIL`) needs the account's address to be confirmed, and replaces its password, drops its second factor and recovery codes, revokes its tokens and ends its sessions, in case someone else made the account first.

**A person's data has to be erased (data subject request).** `./joobqui accounts:erase EMAIL --yes` or `POST /api/v1/users/:id/erase`; `GET /api/v1/users/:id/export` first if they asked for a copy. Backups still hold them (see "Retention").

## Migrations

Table mappings live in `src/db/schema.cr`. Timestamped migration classes live in `db/migrations/` (at the repository root, not under `src/`); each subclasses `CQL::Migration(<version>_i64)` and implements `up` and `down`. Use `schema.table` / `schema.<table>.create!` to create tables and `schema.alter` for column, index and foreign-key changes. Keep the schema declaration and model properties current. Use `check`, `unique` and `foreign_key` for constraints. Declare PostgreSQL `TEXT`/`TIMESTAMPTZ` with native `sql_type: :text` / `sql_type: :timestamptz` options. Composite primary keys and expression defaults/indexes retain small `schema.exec` statements where the DSL cannot express the existing definition.

`JoobQUI.migrate!` runs at startup, before tasks or the server; queue workers do not migrate. To migrate separately without starting the server or connecting to Redis:

```sh
DATABASE_URL=postgres://localhost/joobqui crystal eval 'require "./src/db/schema"; JoobQUI.migrate!'
```

Database setup and the migration runner live in `src/initializers/database.cr`; pool initialization stays in `src/db/schema.cr`.

The runner uses `CQL::Migrator` with `auto_sync: false`. CQL owns `cql_schema_migrations`, the PostgreSQL advisory lock, and the transaction around each pending DDL batch. No second ledger or application migration lock is needed. `migration_namespace` selects `JoobQUI::Migrations` from CQL's global registry; no migrator subclass is required. Startup retains the existing PostgreSQL retry policy (`JOOBQUI_BOOT_WAIT_SECONDS`).


This application is pre-production. Migrations target databases created through CQL; there is no import of the former `joobqui_migrations` ledger, partial-schema repair, or old-account/token backfill. Recreate disposable development databases that only have the old ledger. No database reset runs automatically. PostgreSQL uses CQL's built-in driver, with no separate `pg` shard.

For a new migration, add `db/migrations/<YYYYMMDDHHMMSS>_<name>.cr` in the `JoobQUI::Migrations` namespace. Choose a version later than the existing versions, update the corresponding schema and models, and test both fresh installs and upgrades. For example:

```crystal
require "cql"

module JoobQUI::Migrations
  class AddAccountLocale < CQL::Migration(20261101090000_i64)
    def up
      schema.alter :accounts do
        add_column :locale, String, null: false, default: "en", size: 10
      end
    end

    def down
      schema.alter :accounts do
        drop_column :locale
      end
    end
  end
end
```

Migrations implement `up` and `down` using CQL's table and alteration APIs. Rollback drops the affected columns or tables and their data; use a disposable database when testing `down` and reapplying `up`. CQL manages transactional DDL and migrations that explicitly disable it. See the [CQL migration guide](https://github.com/azutoolkit/cql/blob/master/docs/how-to/migrations/create-migration.md) and [CQL examples](https://github.com/azutoolkit/cql/tree/master/examples/migrations).

Existing migrations: `add_role_to_accounts` (old accounts become operators, the oldest active one an admin, or the oldest of all when none is active; a database that already ran the earlier version keeps what it got), `create_audit_events`, `create_tokens`, `tokens_creator_and_unique_names` (renames later tokens whose names collide ignoring case, then adds the unique index), `add_email_verified_to_accounts`, `create_notification_channels`, `add_oidc_to_accounts`, `add_mfa_to_accounts` (also `mfa_recovery_codes`), `add_role_locked_to_accounts`, `authly_request_replays` (the table is unused; the migration stays because databases have applied it, and nothing is dropped from a database), `create_settings`, `create_worker_join_tokens`.

## Upgrading to JoobQ 0.9 (JoobQ Pro in the `joobq` shard)

This release moves to JoobQ 0.9.0, which carries JoobQ Pro in the open-source `joobq` shard (`require "joobq/pro"`).
The `joobq_pro` shard and the JoobQ Pro licence key are gone: workflows, batches, rate limits, unique-job modes,
latency percentiles and alerts are always available on a running server, and no route answers `402 pro_required`.

The same release removes licensing from JoobQUI. The server is MIT licensed, needs no licence and makes no outbound
call to JoobQ. Single sign-on, audit streaming to a SIEM and any number of accounts work on every server.

For a server that ran with a licence:

- **Order.** Upgrade the web process and every `--worker` process together. The worker-join bundle no longer carries
  the `licence` and `pro` fields.
- **Sign-in.** **Sign in with JoobQ** is gone. People sign in with a local account or through your own OpenID Connect
  provider. Before you upgrade, make sure an admin can sign in that way: `./joobqui accounts:create EMAIL USERNAME
  --role admin` makes a local admin.
- **Console and commands.** The Licence card of the Settings page is gone, and so are the commands `connect`,
  `disconnect`, `setup:import-license`, `license:status` and `license:refresh`: remove them from scripts and health
  checks. `doctor` reports no licence, and `version` no longer prints `licensing` or `license_keys`.
- **Answers.** No route answers `402 paid_license_required`, `402 sso_upgrade_required` or `403 enterprise_required`,
  and the live stream is no longer closed for a licence. The codes stay in the error registry, marked retired.
- **Environment.** These variables are ignored: `JOOBQUI_ENROLLMENT_TOKEN` (`_FILE`), `JOOBQUI_PORTAL_URL`,
  `JOOBQUI_DEPLOYMENT_NAME`, `JOOBQUI_LICENSE_DEV_BYPASS`, `JOOBQUI_LICENSE_PUBLIC_KEYS` (`_FILE`),
  `JOOBQ_PRO_PUBLIC_KEYS`, `JOOBQ_PRO_LICENSE` (`_FILE`), and the older `JOOBQUI_LICENSE` (`_FILE`, `_PATH`) and
  `JOOBQUI_SAAS_*` variables. At start the server prints one warning for each of them that is set (`WARNING: NAME is
  set but no longer read`), and carries on. Remove them. `JOOBQUI_PUBLIC_URL` is no longer locked: change it on the Settings page like any other
  setting.
- **Leftovers.** `joobqui:license:*` keys in Redis and the licence fields of the bootstrap file (`joobqui.conf`) are
  harmless: nothing reads them.
- **Network.** The server no longer calls `app.joobq.io`; an egress rule for it is not needed.

For every server:

- **Builds** need no GitHub token. Drop `--secret id=github_token,...` from `docker build`, `--build-secret
  github_token=...` from `fly deploy` and the `GITHUB_TOKEN` variable of a Render service. The build flag
  `-Ddev_bypass` no longer exists: drop it from your own build commands.
- **Your own Crystal workers.** Depend on `joobq` alone and load Pro with `require "joobq/pro"` after
  `require "joobq"`. The `JoobQPro::*` names, the `joobq_pro:` Redis keys and the JQ-7xx codes are unchanged;
  `JoobQPro::Licensing` and `JoobQPro::LicenseError` no longer exist, and JQ-601..605 are retired.
- **Clients.** `GET /api/v1/capabilities` keeps `pro` (always `true`), `pro_lapsed` (always `false`) and
  `siem_streaming` (always `true`) for consoles and SDKs built earlier.


## Upgrading to JoobQ 0.8 (the `joobq:v1` keyspace)

This release moves to JoobQ 0.8.2 and joobq-pro 0.8.0. Every Redis key JoobQ owns is under `joobq:v1:`, named by
`JoobQ::Keys` (a queue's waiting list is `joobq:v1:queue:<name>`; 0.7 and earlier used the bare queue name). The console,
the SDK gateway and the SDK job writer call `JoobQ::Keys`; nothing here spells a JoobQ key. A Redis that holds only the
old keys reads as empty (no waiting job, no dead letter, no counter) until it is migrated. Jobs the gateway writes
carry `"v": 1`, the stored job format.

1. Stop every process on the Redis: the web instances (the SDK gateway), the SDK workers, every `--worker`, every
   joobq-pro `Worker`. Running 0.7 and 0.8 processes against one Redis is not supported. Drain or wait out the SDK
   leases before you stop the server: only a running server's sweeper settles a lease (`ZCOUNT joobqui:sdk:leases <now ms>
   +inf` is 0 when none is open). A web or `--worker` process that starts on an unmigrated Redis logs an error naming
   `keyspace:migrate` (`JoobQUI::KeyspaceCheck`).
2. `./joobqui keyspace:migrate --dry-run` lists what would move and moves and renames nothing. A list is moved as a queue
   only if the configuration names it, `--queue NAME` names it (repeatable), or `--all-found` is given: the task finds
   every Redis list outside `joobq:*`, `joobqui:*` and `joobq_pro:*` (SDK queues, the engine's `wf_activities`,
   `wf_activities~<set>`, `wf_activities:<task queue>`) and never renames one nobody named, since a shared Redis may hold
   other applications' lists. With none of `--queue`, `--all-found` and `--leave-unnamed`, a run that finds such lists
   moves nothing and exits 1; `--leave-unnamed` leaves them (warns, exit 0); with `--queue` given the others are left
   with a warning and exit 0. Use `--all-found` only after the dry run lists nothing but your queues, otherwise name them
   with `--queue`. The move calls `JoobQ.migrate_keyspace!`, which renames the lists and every unversioned `joobq:` key
   and does nothing the second time (`Nothing to migrate.`). The task refuses, before writing anything (audit log
   included), while a JoobQ worker has a heartbeat or an SDK lease in `joobqui:sdk:leases` has not expired (`--ignore-leases`
   when the SDK workers are gone); expired leases are reported and fine, the new server's reaper requeues them onto the v1
   list. That is all it can see: the web server, the SDK workers and the Pro workers are not seen (a Pro `Worker` with a
   delivery runtime does not start a JoobQ queue, so it leaves no heartbeat), and stopping them is yours to do. A Redis
   error half way exits 1 with "may be partly moved" and an `interrupted` failure row; run it again, it is idempotent.
   The move is audited as `keyspace.migrate` by `cli:<user>` (the `USER` or `LOGNAME` of the shell; `cli:unknown` in a container that sets neither, so pass `-e USER=<you>` to `docker compose run` to name yourself), with counts only. In Compose: `docker compose pull app`,
   then `docker compose ... run --rm app ./joobqui keyspace:migrate ...` with the app services stopped.
3. Start the new server, then the workers.

A lease claimed by a gateway older than 0.7 leaves its copy in JoobQ's shared processing list, which this release no
longer settles: go through 0.7 first, or wait for `ZCARD joobqui:sdk:leases` to be 0. Embedding JoobQ in your own
application instead? The call is `JoobQ.migrate_keyspace!(queues: [...])`.

Not moved, because they are the gateway's own: `joobqui:*` (leases, in-flight copies `joobqui:sdk:processing:*`, batches,
schedules) and the `joobq:unique:*` locks of SDK jobs.

## Upgrading to JoobQ 0.7

This release moves to JoobQ 0.7.1 and joobq-pro 0.5. Every `--worker` process and every joobq-pro `Worker` is a JoobQ
process; so is the web process (its conductor).

1. Stop the SDK workers (the processes that use the SDKs) and let them report what they hold to the OLD server, which
   keeps running: a lease settles only through a gateway call (complete, fail, ack) or the old gateway's sweeper, which
   takes back an expired lease.
2. Wait until no SDK lease is open: `ZCARD joobqui:sdk:leases` is 0.
3. Stop every old process: the 0.5 workers, the joobq-pro `Worker`s and the old web instances (the SDK gateway). An old
   worker registers no heartbeat, so a 0.7 process cannot tell it is alive.
4. Check that the lists the old processes held are empty:
   `redis-cli --scan --pattern 'joobq:processing:*' | xargs -r -n1 redis-cli llen` prints only zeros. Otherwise the
   first 0.7 process recovers a non-empty list as a dead process's jobs and puts them back on their queue while an old
   worker may still run them: the job runs twice. Delivery is at least once in any case, so give jobs with side effects
   a dedupe key.
5. Start the new processes, server first.

What else changes: coded JoobQ errors end with ` [JQ-n] <url>` (`[JQ-401] https://joobq.io/errors/JQ-401`), in logs and
in the error text the console shows; job lists are first in, first out, and the console lists waiting and processing
jobs from the head (next to run first); Redis 6.2 or newer is required (`BLMOVE`, `LMOVE`).

## Workflow schedules, search attributes and updates

**Who conducts SDK workflows.** Every web process runs a conductor-only JoobQ Pro `Worker`: it
decides the runs of SDK workflows compiled from blueprints and sends their steps to `wf_activities:<task_queue>`,
which SDK workers lease through the gateway. Several instances are safe (each decision is an atomic append). It also
decides any other run on the same Redis, so every process that conducts workflows there, Crystal workers included,
must run JoobQ Pro 0.4.1 or later: an older engine ignores task queues and sends SDK steps to Crystal workers.

**Where schedules fire.** `/api/v1/workflow-schedules` stores schedules in Redis; it does not fire them. A schedule fires only in a process that runs the JoobQ Pro `Worker` with its scheduler on (the default), or in the web process when `JOOBQUI_WORKFLOW_SCHEDULER=true` (off by default; it runs the engine's own scheduler loop, so enabling it on several instances, or next to workers, starts nothing twice: one process holds the lease, and every fire time has one run id). With neither, schedules just wait and `GET /api/v1/workflow-scheduler` shows `leader_alive: false`. These are not the JoobQ `schedulers:` of the YAML, which `./joobqui --worker` fires. The workflow a schedule starts must be registered by some process (a worker's `register`, or the web process's `Server#register`) before the schedule is created.

**Search attributes.** Names are registered once, with a type that never changes and no way to remove them, either by an admin (`POST /api/v1/workflow-attributes`) or at start-up from `JOOBQUI_WORKFLOW_ATTRIBUTES` (`customer:keyword,total:int`; types `keyword`, `int`, `float`, `bool`, `time`; a typo is logged and skipped, a clash with a registered type is logged as an error). Values are stored unmasked in the workflow history (and so in Redis and backups), and the API masks them by name in every answer: do not store a secret in an attribute, and do not name one `token`, `secret`, `password` and the like unless you want it masked (such a name also cannot be used in a search). An attribute index is derived from the run's history; a crash between the two is repaired by the engine's reconciler within about a minute.

**Updates, replay and migration run in the web process.** `POST …/updates/:name` validates in the web process: a handler that names a Crystal validator (`Updates.validator`) is refused as `unknown_validator` unless the web process registered the same validator. Replay and migrate need the web process to know the definition (registered by a worker or the server) and the validators the same way. A replay or migration of a long history is refused over 20,000 events.

## Polyglot SDK workflows

Every SDK workflow is conducted by the engine. An SDK worker registers its workflow's blueprint
(`POST /api/v1/sdk/blueprints`), which the web process compiles into an engine definition on the blueprint's
`task_queue`; a start (`POST /api/v1/sdk/workflows`, or a workflow schedule) begins a run of the newest one. The engine
decides every step (waits, timers, retries, compensation, child runs) and sends each step to
`wf_activities:<task_queue>`, where SDK workers lease it and report its outcome. A workflow name that a Crystal worker
defines cannot be taken over by a blueprint (`409`). A start of a name nobody registered is refused (`422`).

## A Pro batch stays pending

A batch (`POST /api/v1/sdk/batches`) counts each member once, when the gateway sees it complete or dead-lettered (a
failure with no retry left, a non-retryable error, a lease that expired with no retry left, a job that expired before it
ran); a retry is not an outcome. `on_failure` fires at the first dead member, `on_complete` (and `on_success` when none
is dead) once every member is counted, each exactly once, by the Redis script that counts the outcome.

Find the members that have not reported: `GET /api/v1/sdk/batches/<id>` gives `pending`; in Redis the members are
`SMEMBERS joobqui:sdk:batch:<id>:members` and the counted ones `HKEYS joobqui:sdk:batch:<id>:outcomes`. Look each missing
jid up in the console (its queue, the delayed and retrying jobs, the dead letters). The usual causes:
- **Still working.** It is waiting, delayed or retrying, or no SDK worker serves its queue (Workers page; a paused or
  throttled queue). It counts when it ends.
- **Deleted.** A member deleted from its queue in the console never reports, so its batch stays `pending` for good and
  `on_complete` never fires: run the follow-up work yourself. Re-driving a dead member does not change a batch that
  already counted it.
- **The record is gone.** An outcome that finds no record (past its retention, at least 30 days, or Redis lost it) is
  not counted, and the log has `An outcome of batch <id> found no batch record (expired or never written); not counted`.
- **A callback was not written.** `Batch <id>: callback <kind> was not written: its queue is not a list key` means the
  callback's queue name is now some other kind of Redis key. Remove or rename that key; the callback is written by the
  next outcome of the batch (when no member is left to report, run the callback's work yourself).

Batches need a single Redis (no Cluster) and a `noeviction` policy (see "Several instances").

## Several instances and leader leases

Instances of the web process share what matters through PostgreSQL and Redis (the list is under "Several instances" in `frontend/docs/api-contract.md`). Two jobs must run on one instance only, so each instance asks Redis for a lease (`SET NX PX`, 30 seconds, renewed every 10; the value is a random owner, so only the holder can extend or release it):

| Lease | The holder does |
|---|---|
| `joobqui:lease:alerts` | sends alert notifications (every instance evaluates the rules and raises its own alerts, but only the holder sends) |
| `joobqui:lease:retention` | purges the audit log (once a day) |
| `joobqui:lease:siem` | streams the audit log to the SIEM (see "Audit streaming to a SIEM") |
| `joobqui:retention:lease` | purges dead letters and prunes finished workflows (taken for each pass, at most 5 minutes, released when the pass ends; every instance tries it each interval) |
| `joobq_pro:wf:sched:leader` | fires workflow schedules (10 seconds, renewed by the scheduler every second; held by whichever process runs the engine's scheduler: a workflow `Worker`, or the web process with `JOOBQUI_WORKFLOW_SCHEDULER=true`) |

A holder that cannot reach Redis stops acting as leader no later than its lease can have passed to another instance; one that dies is replaced within 30 seconds. An orderly shutdown (SIGINT or SIGTERM) releases the leases, so a restarted instance or its neighbour takes over at once; after a crash or a kill nothing releases them and the next holder waits for them to expire (up to 30 seconds). `JOOBQUI_ALERT_NOTIFICATIONS=off` keeps an instance from taking part. What stays per instance: alert state (what is firing, who acknowledged it: an acknowledgement sent to another instance answers `404`), the telemetry history and the request metrics; if that matters, send console traffic to one instance. Behind a proxy set `JOOBQUI_CLIENT_IP_HEADER`, or the rate limits count the proxy as one client. The SDK gateway needs no affinity either: leases, waits and delayed jobs are in Redis, and every instance's sweeper claims each change atomically, so SDK workers can poll any instance (`deploy/selfhosted.compose.yml` runs `JOOBQUI_SELF_HOSTED_REPLICAS` instances behind `deploy/Caddyfile.selfhosted`; gateway throughput: `bench/BASELINE.md`).

Redis: version 6.2 or newer (the SDK gateway claims a task with `LMOVE`, a 6.2 command; the throttles are Lua scripts that read the clock with `TIME` and write), a `noeviction` or `volatile-*` policy (so a session revocation is not evicted; with Pro batches use `noeviction`: a batch record has an expiry, so a `volatile-*` policy may evict it under memory pressure, and its callbacks with it), one host or a unix socket. Not supported: Sentinel and Cluster. TLS (`REDIS_TLS`, `rediss://`) verifies the certificate chain and the server name: the host (a DNS name, or an IP literal) must match a DNS or IP entry of the certificate's subject alternative names (the common name only when there is no DNS entry), TLS below 1.2 is refused, and no server name (SNI) is sent, so a server that picks its certificate by name needs a default one. `REDIS_CA_FILE` adds authorities to the system's, it does not replace them. `REDIS_TLS_VERIFY=false` turns both checks off and is logged as "NOT verified". Upgrade note: a Redis reached by a name or address its certificate does not list now fails at start (an IP address needs an IP entry): fix the certificate or the host, or set `REDIS_TLS_VERIFY=false` for the time being. Any `REDIS_URL` is applied to JoobQ's own store too (JoobQUI installs a store for it and rebuilds JoobQ's delayed-job scheduler on it); the pool size and timeout come from `REDIS_POOL_SIZE`/`REDIS_POOL_TIMEOUT`, else from the YAML file (200 and 2.0 in `config/joobq.production.yml`), else 500 and 2.0.

## Worker build ids and cancellation scopes

**Build ids.** A JoobQ Pro worker started with `JOOBQ_PRO_BUILD_ID` (or `build_id:`) names the code it carries, joins a compatibility set (builds whose workers may run each other's runs; a build that names none starts its own set) and reports every 3 seconds (alive for 10). A run is pinned to a set **when it starts** (the workflow's promoted default, or the `build` of the start request) and only workers of that set run its activities; with no default a run is not pinned and any worker runs it. `GET /api/v1/workflow-builds` lists the sets with their live workers, backlog and pinned runs. **A pinned run whose set has no live worker waits**: it is never run by another build (except its compensations, which fall back to the shared queue so a cancel still unwinds), and its workflow `timeout_ms` still applies. `stalled: true` on a set, or `build_status.waiting` on a run, means exactly that: start a worker of the build, or re-pin the run.

*Rolling deploy rule.* A process from before build ids cannot read the `build_pinned` event. **Upgrade every process (workers, orchestrators, this web process, anything that loads histories) before the first promote or re-pin**; pinning at start only adds fields older code ignores. The order for a new build: deploy the new workers with the new `JOOBQ_PRO_BUILD_ID` (and `compatible_with` an older build only if its runs can continue on the new code), promote it (`POST /workflow-builds/:build/promote`, admin; open runs keep their pin), watch `pinned` on the old set fall as its runs finish, optionally drain it (`POST /workflow-builds/:build/repin`, admin, 200 runs per call: it states that the target build can carry those runs' histories, which the engine does not check), stop the old workers when `GET /workflow-builds/pinned` no longer lists the set, then retire the old build. **Retiring cannot be undone**; it is refused (`409 build_in_use`) while the build is the last of its set and is a default or has pinned runs, and `force` leaves those runs waiting for a worker until they are re-pinned. Runs started before build ids existed are not pinned and are not listed. A worker that hangs without crashing still counts as alive until it stops reporting. A worker of a build runs two queues (the shared one and its set's), so up to twice as many activities can run at once. Build ids are for activity code: a *definition* change still needs the versioning gates or `migrate`.

**Scopes.** A scope groups steps that can be cancelled as a unit (`POST /workflows/:id/scopes/:scope/cancel`, operator) while the rest of the workflow goes on; a `non_cancellable` scope is cleanup that still runs when the workflow is cancelled, times out or fails (so a workflow ends later than its `timeout_ms` by the cleanup's duration). Cancelling a scope waits for activities already executing (bounded by their own `timeout_ms`, 10 minutes by default), then compensates its completed steps newest first; a failing compensation ends the scope `compensation_incomplete` and the workflow goes on. A scope is a flat group (no nesting), a scope's steps are `cancelled` (a finished state with a null output), and cancelling does not cancel updates in flight. The same upgrade rule applies: finish upgrading every process before a definition with scopes is registered, since older code cannot fold the scope events.

## Metrics and what to watch

`GET /metrics` (Prometheus text) needs a viewer token or session. Make a token with the viewer role on the Access page (or `HASH:viewer` in `JOOBQUI_API_TOKENS`) and give it to Prometheus as a bearer credential (`authorization: {type: Bearer, credentials: …}`; a full example is in `frontend/docs/api-contract.md`). Scrape every instance. Useful signals: `joobqui_queue_size` and `joobqui_queue_dead` growing, `joobqui_workers_registered` at 0 (no worker is alive), `joobqui_leader{role="alerts"}` summing to 0 or to more than 1 across instances for longer than a minute, `joobqui_api_requests_total{status_class="5xx"}`, `joobqui_metrics_truncated` at 1 (more than 200 queues), `joobqui_workflow_pruned_total` (workflows deleted by retention), with an archive `joobqui_workflow_archive_failures` above 0 (runs retention could not archive and so did not delete) and `joobqui_workflow_retention_skipped_total` rising (an instance without the archive holds the retention lease), `GET /api/v1/workflow-builds` reporting a set `stalled` (activities queued for a build with no worker alive), and, when you rely on workflow schedules, `GET /api/v1/workflow-scheduler` reporting `leader_alive: false`. The Alerts page evaluates the metrics the workers publish; channels (email, Slack, PagerDuty, webhook) notify on them.

Webhook channels: https only; the address is resolved first and refused if it is private, loopback, link-local, carrier-grade NAT, multicast or reserved (IPv4 or IPv6, including IPv4 inside IPv6); the connection goes to the address that was checked, and redirects are not followed. `JOOBQUI_ALLOW_PRIVATE_WEBHOOKS=true` lifts that, for development only. Each send is tried three times (pauses of 1 and 5 seconds); a destination that is down longer loses that notification (the alert stays on the Alerts page). Deliveries carry `X-JoobQUI-Delivery` and, with a secret, `X-JoobQUI-Timestamp` and `X-JoobQUI-Signature` (HMAC-SHA-256 of `<timestamp>.<body>`). A channel can be tested once every 5 seconds. Email channels need SMTP (below).

Mail (password reset, email confirmation, email channels) is sent only when `EmailService.ready?` says so, the one test the sender and the start-up checks share: `SMTP_HOST` is set to something other than `smtp.example.com` and `SMTP_USERNAME` is not empty (nor `...`); for the links `JOOBQUI_PUBLIC_URL` must be set too. STARTTLS is the only mode, so a relay with no login is not usable. Without it a reset request is accepted and the log says nothing was sent.

### Health probes

| Probe | Answers | Checks |
|---|---|---|
| `GET`/`HEAD /healthz` | `200 {"status":"ok"}` | The process answers; touches no dependency |
| `GET`/`HEAD /readyz` | `200 {"status":"ok"}`, or `503 {"status":"unavailable","checks":{"redis":"ok","database":"fail"}}` | Redis `PING`, PostgreSQL `SELECT 1` and the migrations applied |

Both are public. They return no error text, host or version. `/readyz` runs the checks at most once a second (the verdict is cached 1 s) and bounds each to 500 ms. While the setup wizard runs, `/healthz` is `200` and `/readyz` is `503 {"status":"setup_required"}`. A `--worker` process has no HTTP listener. `/joobq/health/check` keeps working. The probes need no public exposure: a proxy may restrict `/healthz` and `/readyz` (and `/metrics`) to the internal network or the load balancer's own checks.

Decision: the image `HEALTHCHECK`, the Compose health check and Fly's check use `/healthz`. Liveness must pass during the setup wizard and must not mark the app unhealthy when a store is down, or Compose dependents and Fly would never route to a first-run server. Use `/readyz` for load balancers and Kubernetes readiness probes.

```yaml
livenessProbe:
  httpGet: {path: /healthz, port: 4000}
  periodSeconds: 15
readinessProbe:
  httpGet: {path: /readyz, port: 4000}
  periodSeconds: 5
startupProbe:            # the migrations run before the server listens: allow up to 5 minutes
  httpGet: {path: /healthz, port: 4000}
  periodSeconds: 5
  failureThreshold: 60
```

## Deployment state

- **Dockerfile.** One image, `Dockerfile.selfhosted`, built from the repository root with no token (every shard is public; an optional `proxy_ca` BuildKit secret adds a CA for the build's downloads). It starts with Node 22 generating the console (`NUXT_APP_BASE_URL=/ui/ NUXT_PUBLIC_MOCK_MODE=false`) and `crystallang/crystal:1.22.2-alpine` building a `--release --static` binary, then copies it into Alpine 3.24 with `TZ=UTC` and `CRYSTAL_ENV=production` (the YAML, the session secret rule and the start-up checks apply), runs as the unprivileged UID 10001 (`joobqui`) and declares port 4000 (`PORT` changes it). It holds `src/self_hosted.cr` as `/app/joobqui-selfhosted` (also `./joobqui`), with `public/`, `config/` and the console (`public/ui`), `JOOBQUI_DATA_DIR=/data` (a `VOLUME`, mode 0700), `CMD ["./joobqui-selfhosted"]`, and a `HEALTHCHECK` on `GET /healthz`. A queue worker from that image is `./joobqui-selfhosted --worker`, which serves no HTTP: run it with `--no-healthcheck` (or `healthcheck: {disable: true}` in Compose). The demo worker is not in the image.
- **Published images.** CI's `publish-selfhosted-image` job (`.github/workflows/ci.yml`) pushes `Dockerfile.selfhosted` to `ghcr.io/azutoolkit/joobqui-selfhosted` as `:latest`, `:master` and `:sha-<first 12 characters of the commit>` after every green push to master (all other CI jobs passed). It logs in with the job's own `GITHUB_TOKEN` (`packages: write`); the image's `org.opencontainers.image.source` label links the package to this repository. Before pushing it checks `version`, user 10001 and the HEALTHCHECK, and boots the image on an empty `/data` until `/joobq/health/check` answers `setup_required`. A tag `vX.Y.Z` publishes `:vX.Y.Z` from `.github/workflows/release-image.yml`. `:latest` follows master, so production deployments pin a `:vX.Y.Z` or `:sha-…` tag (`JOOBQUI_SELF_HOSTED_IMAGE`). A new package starts private: make it public once in its GitHub package settings.
- **fly.toml.** App `joobqui`, region `ewr`, a `web` and a `worker` process, port 8080, `CRYSTAL_ENV=production`, `CRYSTAL_WORKERS=1`, `REDIS_HOST` an Upstash host, `JOOBQUI_CLIENT_IP_HEADER=Fly-Client-IP`, `force_https`, an HTTP check on `/healthz`, 1 GB shared CPU, `min_machines_running = 1`. Secrets (`SESSION_SECRET`, `DATABASE_URL`, `REDIS_PASS`, and whichever of `JOOBQUI_SECRETS_KEY`, `SMTP_*`, `JOOBQUI_OIDC_*` you use) go in `fly secrets set`; `JOOBQUI_PUBLIC_URL` is not secret and goes in `[env]`, not the file. It sets no `JOOBQUI_PUBLIC_URL` (commented) or `SMTP_HOST`, so the production start-up warns that reset mails cannot be sent. The worker runs the YAML schedules and queue jobs (see "Processes"); workflow schedules need `JOOBQUI_WORKFLOW_SCHEDULER=true` on web or your own workflow worker. `fly.toml` sets no `REDIS_TLS`. The Upstash host in it does not resolve from outside Fly's network (checked 2026-10-23: the name was unknown), so whether that endpoint needs TLS is unverified: open the database in the Upstash console and, if its connection string starts with `rediss://`, set `REDIS_TLS=true` (and the port shown there) in `[env]`; if the host name no longer exists, create the database again and update `REDIS_HOST`, `REDIS_PORT` and the `REDIS_PASS` secret.
- **Start-up checks** (`JoobQUI.boot_checks!`, production only): the server refuses to start when `JOOBQUI_REQUIRE_EMAIL_VERIFICATION` is on without mail being ready (`SMTP_HOST`, `SMTP_USERNAME`) and `JOOBQUI_PUBLIC_URL`, and (earlier, from `src/initializers/secret_check.cr`) when `SESSION_SECRET` is missing, shorter than 32 characters or one character repeated. In any environment it stops when `JOOBQUI_MFA_REQUIRED_ROLES` names something that is not a role, when `JOOBQUI_OIDC_ISSUER` is set without the client id, secret and `JOOBQUI_PUBLIC_URL` (or with a role map it cannot read), and when the Redis settings cannot work (an unreadable CA file, TLS asked for on a unix socket, a bad number). It warns, in production, when `JOOBQUI_CLIENT_IP_HEADER` is unset and when mail cannot be sent. With `CRYSTAL_ENV` unset it prints a warning if `FLY_APP_NAME` is set or `DATABASE_URL` is not local.

## Deploying the website to Render

Render runs one thing from `render.yaml` (a Blueprint): the public website (`joobq-website`, a static site built
from `website/`, with the documentation site of `docs/site` at `/docs`; see `website/MAINTAINING.md`). JoobQUI itself
is not hosted there: operators run the server, their workers, Redis and PostgreSQL themselves
(`Dockerfile.selfhosted`, `deploy/selfhosted.compose.yml`).

1. **Apply the Blueprint.** Render dashboard > New > Blueprint > `azutoolkit/joobqui`, branch `master`. Render asks
   for the value marked `sync: false`: `SITE_URL`, the site's public address, `https://www.joobq.io` (www is
   canonical; the apex redirects to it).
2. **Custom domains.** `render.yaml` declares `joobq.io` and `www.joobq.io`, and Render shows the DNS records each
   needs under the service's Settings > Custom Domains.
3. **Deploys.** `autoDeploy` rebuilds the site after a push that changes a path of the service's `buildFilter` in
   `render.yaml`: the website, the documentation and the files its generator reads (`src/**`, `errors/**`,
   `spec/golden/openapi.json`, `deploy/selfhosted.env.example`, `.env.example` and the others listed there).

**Watching the website.** `.github/workflows/website-uptime.yml` asks `https://joobq.io` for a `200` every 15 minutes
(three tries, 30 seconds apart) and checks once a day that the certificates of `joobq.io` and `www.joobq.io` have more
than 14 days left. A failed run is the alert: GitHub notifies whoever last changed the schedule. It checks from one
place and GitHub can start a run late, so it is a stopgap until an outside uptime monitor watches the site.


## Commands

    bin/joobqui-selfhosted accounts:create EMAIL USERNAME [--role ROLE]   # password from JOOBQUI_ACCOUNT_PASSWORD or asked for; the first account is an admin, later ones operators unless --role
    bin/joobqui-selfhosted accounts:role EMAIL ROLE                       # ends the account's sessions; refuses to demote the last active admin
    bin/joobqui-selfhosted accounts:erase EMAIL --yes                     # irreversible; refuses the last active admin; --yes is required
    bin/joobqui-selfhosted accounts:mfa:reset EMAIL                       # removes the second factor, ends the account's sessions and revokes its tokens
    bin/joobqui-selfhosted invites:create [DAYS] [--role ROLE]            # a one-use invite code, 1 to 365 days (7), for the role (viewer)

These run instead of the server, need `DATABASE_URL` and `SESSION_SECRET` (the application will not load without them) and Redis, apply the table creation and migrations first, and write audit rows with the actor `cli:<operating system user>` (from `USER` or `LOGNAME`). A mistyped `task:name` is refused with the usage and exit status 1. A task is a separate process: the 30-second caches of a running server (an account's standing and its second-factor duty) are not reset by it, so a role change, deactivation or second-factor reset made on the command line reaches the running server's decisions after up to 30 seconds. The sessions and tokens themselves are ended in Redis and the database at once.

## Mail on Fly

Password reset, email verification and invites by mail need three things: the console's public address, a mail server, and (to make verification mandatory) `JOOBQUI_REQUIRE_EMAIL_VERIFICATION`. `fly.toml` carries a commented `JOOBQUI_PUBLIC_URL`; the mail server's credentials are secrets and never go in the file:

```bash
fly secrets set SMTP_HOST=smtp.example.com SMTP_PORT=587 SMTP_USERNAME=... SMTP_PASSWORD=... \
  SMTP_FROM=no-reply@your-domain SMTP_FROM_NAME="JoobQUI"
# and, after uncommenting JOOBQUI_PUBLIC_URL in fly.toml with the real address: fly deploy
```

`SMTP_USERNAME` must not be empty and `SMTP_HOST` must not be `smtp.example.com`, or the mailer treats mail as not configured (anonymous relays are not supported). Without them the console starts, logs a warning, and the reset and verification pages say that mail cannot be sent.

The verification link asks for the password chosen at sign-up (a wrong one leaves the link usable), so an account made with someone else's address cannot be activated by that person following the link. Its owner uses **Forgot password** instead: a reset link also reaches an account still waiting for confirmation, confirms the address and replaces the squatter's password (an account an administrator switched off gets none). An administrator who activates a waiting account keeps the sign-up password: reset it first if the address may have been taken.

Order matters: web refuses to start when `JOOBQUI_REQUIRE_EMAIL_VERIFICATION` is on and `SMTP_HOST`, `SMTP_USERNAME` and `JOOBQUI_PUBLIC_URL` are not all set, and `fly secrets set` redeploys, so uncomment and set `JOOBQUI_PUBLIC_URL` before (or in the same deploy as) the SMTP secrets and the verification flag. Without `JOOBQUI_PUBLIC_URL` mail counts as not ready even when SMTP is configured. Without `SMTP_FROM`, the server sends from the SMTP user name when that is an address, else from `noreply@` the mail server's host (never a JoobQ address); `SMTP_FROM_NAME` defaults to `JoobQ`.

## Worker on Fly

The `worker` group is `./joobqui --worker`: it skips the start-up checks and the migrations (web owns the schema, so on a first deploy or one with a new migration the worker can start jobs before web has migrated; deploy web first or restart the worker afterwards), it needs the same secrets as web (`DATABASE_URL` is read at load), and it has no health check, so a hung worker is not detected (Fly restarts a crashed one). Each group opens its own Redis pool (`REDIS_POOL_SIZE`, 500 in `fly.toml`), so with both running the database sees up to twice that many connections: lower it if your Upstash plan limits connections.

## Shutting down

On SIGINT or SIGTERM the web process stops accepting requests, then `JoobQUI::Shutdown` (src/initializers/shutdown.cr) runs four steps in order and logs any that fail or time out without skipping the next: the API's background work, `JoobQPro.shutdown` (workflow workers resign the scheduler lease; the metrics, alert and percentile loops stop), `JoobQ.shutdown` (JoobQ's schedulers and queues; it waits for running jobs and puts back any still running at its deadline, so jobs must be safe to run twice) and finally the leader leases (alerts, retention), so no other instance takes over while this one finishes. The two library calls share one 20 s budget (each gets what is left, at least a second). The process exits 3 when a step failed or ran out of time. The Azu server owns the signals, so JoobQUI does not use `JoobQ.forge`'s trap; a `--worker` process does use it (it traps SIGTERM, SIGINT and SIGHUP, exits 0 after a clean shutdown, 3 when jobs were abandoned at the deadline). Give the platform a stop timeout above 20 s (`fly.toml` sets `kill_timeout = '25s'`).

## Console routes with dots in run ids

A deep link or reload of `/ui/workflow-archive/run.v2` (a run id with a dot) now gets the console shell. A missing file of a type the build emits (`.js`, `.css`, `.png`, `.json`, ...) still answers 404, so a run id that ends in one of those extensions cannot be opened by deep link (open it from the list).

## Native CQL database integration

Mappings use CQL's explicit binding APIs. `Record.on(db)` carries the database through reads and record persistence; `Record.insert(db)`, `.update(db)`, and `.delete(db)` provide callback-free statement builders and preserve supplied natural keys. Reuse a `CQL::Binding` across related models. When an operation needs nested transactions, pass the `DB::Transaction` object rather than its connection. CQL borrows these resources and does not close the caller's pool.

Migrations select the `JoobQUI::Migrations` namespace through `MigratorConfig#migration_namespace`, with `auto_sync: false`. Readiness uses `CQL::Migrator.ready?`, which does not create the ledger or acquire a migration lock. Historical migration versions, names, and operation order are retained; already-applied migrations remain skipped. The native TEXT/TIMESTAMPTZ declarations replace application type overrides without an upgrade-time data conversion.

JoobQUI pins [CQL 1.1.0](https://github.com/azutoolkit/cql/releases/tag/v1.1.0), released from [CQL PR 67](https://github.com/azutoolkit/cql/pull/67). Composite-key writes, advanced indexes, SQL default expressions, and application-specific atomic writes remain in JoobQUI.
