# Operations runbook

> **For people who run a self-hosted server**: the published documentation is the place to look, at
> https://www.joobq.io/docs/ (source in `docs/site/`). It has two sections with the same four chapters:
> **Self-hosted server** (`docs/site/operate/`: deploy, scale, manage) and **Workers** (`docs/site/workers/`), with
> troubleshooting for both in `docs/site/troubleshooting/`. This file is the maintainers' runbook: it keeps the detail
> behind those pages, and everything about the portal (Render, Stripe, Authly).


What to back up, what to do when something is lost, which secrets can be rotated and with what effect, how long data is kept, how to run several instances and scrape metrics, and what to do about a leaked API token, a lost phone or an identity provider that is down. Every statement below was checked against the code at the time of writing; where it was not (it needs a running system), it says so. `/joobq/*` (JoobQ's own REST API) is not served: every path under it answers `404`, except `GET` and `HEAD /joobq/health/check`, which is public. Everything an operator or a script needs is under `/api/v1`, with the same audit, roles and redaction.

## Processes

| Process | Command | What it does |
|---|---|---|
| Self-Hosted Web | `./bin/joobqui-selfhosted` | The operator console's API and static files (`/ui/`), live stream, alert rules and notifications, retention tasks, and periodic license heartbeat (`POST /v1/licensing/heartbeat`). Applies migrations at start. |
| Queue worker | `./bin/joobqui-selfhosted --worker` | JoobQ's queue workers and the schedule runner (`schedulers:` in the YAML). Serves no HTTP and continues processing jobs even if the console is soft-locked during a license lapse. |
| Workflow worker | `./bin/joobqui-selfhosted --demo-worker` (or your own) | Runs joobq-pro workflows and, unless built with `scheduler: false`, fires workflow schedules. |
| Self-Hosted CLI | `./bin/joobqui-selfhosted accounts:create …` / `license:status` / `license:refresh` / `doctor` / `migrate` | Runs one-off account, invite, license, migration, or diagnostic tasks on the self-hosted deployment. |

Deploying a licensed self-hosted server from scratch (Compose with the bundled PostgreSQL and Redis, the setup page, connecting, first admin, first SDK worker) is [docs/how-to/deploy-licensed-self-hosted.md](docs/how-to/deploy-licensed-self-hosted.md); `deploy/selfhosted.compose.yml` (its only input is `POSTGRES_PASSWORD` in `deploy/.env`) and `deploy/selfhosted.env.example` (optional overrides only) are its files. There is no licence key to set. Until the server has a licence its setup page offers **Sign in with JoobQ**: the server asks the portal (app.joobq.io) for a device code, shows a short user code on the page and in its log, and an admin of an organization with a paid self-hosted licence approves it on the portal's **Connect a server** page (`/ui/connect`), which shows the server's declared name and address, the address the request came from and its version. Only approve a code your own server shows you. The server polls the portal, and only then does the portal register the deployment (or reconnect the active one at that address, which then stops being licensed); the server saves the licence and a key pair of its own (its check-ins are signed with it) in its encrypted settings file in `JOOBQUI_DATA_DIR`. Without a browser near the server: `bin/joobqui-selfhosted connect --url https://jobs.example.com` prints the code and waits. Unattended installs: create an enrollment token on the portal's licensing page and start the server with `JOOBQUI_ENROLLMENT_TOKEN` (a secret; single use and 24 hours by default) and `JOOBQUI_PUBLIC_URL`; with `DATABASE_URL` and `REDIS_*` in the environment too, no wizard is shown. Every connect, reconnect, enrollment and token creation is mailed to the organization's admins. It checks in every 15 minutes (7 days of grace when the portal cannot be reached after a successful check-in). An organization admin disconnects a server by disabling it on the portal's licensing page. Members of the organization sign in to the console with **Sign in with JoobQ** (their portal role); local accounts keep working beside it. Run `--worker` processes with the same `/data` volume and environment: they read the saved settings, licence included. A worker on another host needs neither: make a join token in Settings → Workers and start it with only `JOOBQUI_URL` and `JOOBQUI_JOIN_TOKEN` (or `_FILE`); it fetches the Redis connection, the payload keys and the licence from the server over HTTPS and follows them, and stops (drained, exit 1) within about a minute and a half of the token being revoked, longer if many workers share one address (see **Join workers** below). The token gives Redis and payload-key access: after revoking a leaked one, change the Redis password and the payload keys. SDK workers reach the server through `/api/v1/sdk` with `JOOBQUI_SDK_TOKEN`, which is checked before the licence: they keep running while a lapsed licence makes the console answer `402`.

**Client address (every rate limit).** Behind a proxy, name the header that carries one address and that the proxy overwrites on every request: `JOOBQUI_CLIENT_IP_HEADER=Fly-Client-IP` on Fly, `CF-Connecting-IP` behind Cloudflare or Render, `X-Real-IP` behind nginx or Caddy that set it. A header that holds a list is believed only for `X-Forwarded-For`, and then the caller is the entry `JOOBQUI_TRUSTED_PROXIES` places from the right (default 1: the proxy appends the address it saw), never the first, which the caller writes. A server that can be reached without the proxy must leave the header unset, or callers choose their own address; a production start warns when it is unset or when the proxy count is not 1 to 10.

**Join workers** (`Api::Resources::WorkerJoin`, `GET /api/v1/worker-join/config`). Limits are per client address (`JOOBQUI_CLIENT_IP_HEADER` when set, else the socket peer; IPv6 counted per /64), shared by every instance through Redis: 20 refused tokens a minute (a working token is checked first and never refused by that count), and 300 lookups of well-formed tokens a minute, checked before PostgreSQL is asked. A worker asks once a minute and every 10 seconds while it confirms a change (three equal answers), so 300 a minute is room for some 50 workers confirming at once behind one address; over it the answer is `429` with `Retry-After` and the worker waits that long. Anything else sending from the workers' address (a broken worker, a scan through the same NAT) uses the same 300, so it can delay their refreshes and with them the moment a revoked token stops them. Over plain HTTP the bundle is refused (`403 https_required`) unless the socket's peer is on the server's own host and the request carries no `Forwarded`, `X-Forwarded-*` or client address header (a proxy on the same host forwards someone else). Behind a TLS proxy the server believes `X-Forwarded-Proto: https` (its first value) only when `JOOBQUI_CLIENT_IP_HEADER` is set, so that proxy must overwrite `X-Forwarded-Proto` on every request, never pass on a client's; `Forwarded` is never read. The bundle carries the server's Redis connection as it is: a join worker on another host needs a Redis reachable from there (the Compose file's bundled Redis is on an internal network and is not), protected by its own password and TLS (`rediss://`, `REDIS_TLS`) since it is then reachable over a network; set `REDIS_URL` or `REDIS_HOST` (and `REDIS_CA_FILE`, never sent) on the worker when it reaches Redis by another address.

**First start without configuration.** Started with no saved settings and none of `DATABASE_URL`, `REDIS_URL` or `REDIS_HOST`, or with no licence yet, the web process runs a setup wizard instead of the server: it prints a one-time code in its log, the admin opens the server, enters the code and the public address, chooses **Sign in with JoobQ** and has the code approved on the portal, then enters Redis and PostgreSQL (a server configured by its environment skips this part), and the server saves them (with secrets it generates) encrypted in `JOOBQUI_DATA_DIR` (`/data` in the image; mount a volume there) and restarts into the server. Variables in the environment always win over what was saved. A Redis-only deployment on the default localhost Redis sets none of those names: give it `JOOBQUI_SETUP=off`. Run the wizard with one instance; the wizard page is plain HTTP, so open it through your TLS proxy or from a trusted network. Back up `/data` with the database: losing `joobqui.conf` (or its key, `joobqui.key` or `JOOBQUI_BOOTSTRAP_KEY`) loses the generated secrets, and with them second factors, notification channel secrets and sealed job payloads, the licence and the installation key (connect again to get them back: an admin first disables the old server on the licensing page, because a reconnect with another key is refused while the deployment is active). With `JOOBQUI_SETUP=off` a server without a licence refuses to start and says how to connect it.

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
| `joobqui:license:active_token:<deployment>`, `joobqui:license:pro_token:<deployment>` | the licence token the heartbeat renewed, and the Pro token published for joobq-pro in this process and in local Crystal workers; both come back with the next heartbeat |
| `joobqui:settings:version`, `joobqui:settings:reconnect` | the counter a settings save increments (every web instance reloads the live settings when it changes) and the status of a licence reconnect in progress (without the device code) |

Sessions themselves are not stored on the server: they are encrypted, signed cookies (`Session::CookieStore`). Only their revocations are in Redis.

## Backup and restore

**The data volume (`/data`, `JOOBQUI_DATA_DIR`).** It holds `joobqui.conf`, the bootstrap file the setup page and the Settings page write (encrypted: the connections, the public address, the licence and the server's installation key, and the secrets the server generated: `SESSION_SECRET`, `JOOBQUI_SECRETS_KEY`, `JOOBQUI_PAYLOAD_KEYS`), and `joobqui.key`, its key, unless `JOOBQUI_BOOTSTRAP_KEY` is set. Back the directory up with the database, at the same time; if you keep `JOOBQUI_BOOTSTRAP_KEY` outside, back it up separately (the file is useless without it). Restore both together, with the server stopped. Without the key the server stops at start (`... exists but its key is missing` or `... cannot be opened with this key`); if the key cannot be found, empty the directory and run the setup page again: the licence comes back by connecting again (an admin disables the old server on the licensing page first, then Sign in with JoobQ), but the generated secrets are new, so everyone signs in again and the sealed channel secrets, settings secrets and two-factor secrets saved before cannot be opened (re-enter them; reset the second factors). Jobs sealed with the lost payload key cannot be run (they go to the dead letters).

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
  its start); the licence and Pro tokens, with the next licence heartbeat (`./joobqui license:refresh` runs one).
- workflow definitions are registered by the processes that call `register` when they start (I did not trace where the definition is persisted, so check that your workflows show up after the restart).

Steps: bring Redis back, restart the application instances and the workers (so they register again), check `/api/v1/capabilities` and the console's workers page, tell job owners what was lost, re-create alert rules and unpause schedules that were paused. Accounts, tokens, the audit trail and notification channels are in Postgres and are untouched.

## Losing Postgres

Restore the last dump (above). Everything after the dump is gone: accounts created since, token revocations since, audit rows since. Redis state is unaffected. Do not run the application against an empty database in the meantime unless you mean to create the first account again (`accounts:create` makes an admin if the table is empty).

## Settings saved in the console

Every self-hosted process reads the `settings` table at start (after the bootstrap file, with a plain connection to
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
The routes need a console session made by signing in (no token) and stay open when the licence lapsed. A reconnect's
status is kept in Redis (`joobqui:settings:reconnect`, no device code) for every instance to show; the instance that
started it polls the portal. Re-authentication before these changes (a step-up) is a possible follow-up.

The Licence card's **Disconnect** is `joobqui-selfhosted disconnect --yes` (and **Remove the licence anyway** its
`--force`); **Reconnect** runs the device-code connect from the console, saves the new licence in the bootstrap file and
restarts that instance (the portal replaced the deployment's credentials, so the old ones stop working at once); restart
the other instances too. Both are critical audit events.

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
| Pro usage reports (control plane, `pro_usage_reports`: one row per Pro check-in, with the instance id and source address) | none | 90 days. Removed oldest first, 500 rows per table per minute, by the control plane's maintenance sweep (`ControlPlane::Maintenance#sweep`, with the other expired control-plane rows); no audit row. Served by the `pro_usage_reports_reported_at` index. |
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

## Audit streaming to a SIEM (Enterprise)

Set `JOOBQUI_SIEM_URL` (https, no query string or fragment) and `JOOBQUI_SIEM_TOKEN` (sent as `Authorization: Bearer`) under Settings → Audit streaming; both apply within seconds, and saving them needs an Enterprise licence (`403 enterprise_required`). Streaming stops by itself when the licence is no longer Enterprise.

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
| Nothing arrives | Licence is Enterprise; URL and token are both set; `GET /api/v1/capabilities` shows `siem_streaming`; `GET joobqui:lease:siem` has a holder; `joobqui:siem:stats` `last_error`. The first start sends only new events. |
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

Self-hosted table mappings live in `src/db/schema.cr`. Timestamped migration classes live in `db/migrations/` (at the repository root, not under `src/`); each subclasses `CQL::Migration(<version>_i64)` and implements `up` and `down`. Use `schema.table` / `schema.<table>.create!` to create tables and `schema.alter` for column, index and foreign-key changes. Keep the schema declaration and model properties current. Use `check_constraint`, `unique_constraint` and `foreign_key` for constraints. Declare PostgreSQL `TEXT`/`TIMESTAMPTZ` with native `sql_type: :text` / `sql_type: :timestamptz` options. Composite primary keys and expression defaults/indexes retain small `schema.exec` statements where the DSL cannot express the existing definition.

`JoobQUI.migrate!` runs at self-hosted startup, before tasks or the server; queue workers do not migrate. To migrate separately without starting the server or connecting to Redis:

```sh
DATABASE_URL=postgres://localhost/joobqui crystal eval 'require "./src/db/schema"; JoobQUI.migrate!'
```

The control-plane schema is `src/db/control_plane_schema.cr`, and its migration classes are in `db/migrations/control_plane/`. Apply that profile with `bin/joobqui-control-plane migrate` before serving. Shared database setup and migration runners live in `src/initializers/database.cr`; self-hosted pool initialization stays in `src/db/schema.cr`. The runners configure CQL's native migration namespace selection so loading both profiles in a test process cannot run the wrong migrations.

Both runners use `CQL::Migrator` with `auto_sync: false`. CQL owns `cql_schema_migrations`, the PostgreSQL advisory lock, and the transaction around each pending DDL batch. No second ledger or application migration lock is needed. `migration_namespace` selects the correct profile from CQL's global registry; no migrator subclass is required. Startup retains the existing PostgreSQL retry policy (`JOOBQUI_BOOT_WAIT_SECONDS`).

This application is pre-production. Migrations target databases created through CQL; there is no import of the former `joobqui_migrations` ledger, partial-schema repair, or old-account/token backfill. Recreate disposable development databases that only have the old ledger. No database reset runs automatically. PostgreSQL uses CQL's built-in driver, with no separate `pg` shard.

For a new self-hosted migration, add `db/migrations/<YYYYMMDDHHMMSS>_<name>.cr` in the `JoobQUI::Migrations` namespace; use `JoobQUI::ControlPlane::Migrations` in the control-plane subdirectory. Choose a version later than the existing versions, update the corresponding schema and models, and test both fresh installs and upgrades. For example:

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

Existing migrations: `add_role_to_accounts` (old accounts become operators, the oldest active one an admin, or the oldest of all when none is active; a database that already ran the earlier version keeps what it got), `create_audit_events`, `create_tokens`, `tokens_creator_and_unique_names` (renames later tokens whose names collide ignoring case, then adds the unique index), `add_email_verified_to_accounts`, `create_notification_channels`, `add_oidc_to_accounts`, `add_mfa_to_accounts` (also `mfa_recovery_codes`), `add_role_locked_to_accounts`.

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

**Who conducts SDK workflows.** With a Pro licence every web process runs a conductor-only joobq-pro `Worker`: it
decides the runs of SDK workflows compiled from blueprints and sends their steps to `wf_activities:<task_queue>`,
which SDK workers lease through the gateway. Several instances are safe (each decision is an atomic append). It also
decides any other run on the same Redis, so every process that conducts workflows there, Crystal workers included,
must run joobq-pro 0.4.1 or later: an older engine ignores task queues and sends SDK steps to Crystal workers.

**Where schedules fire.** `/api/v1/workflow-schedules` stores schedules in Redis; it does not fire them. A schedule fires only in a process that runs the joobq-pro `Worker` with its scheduler on (the default), or in the web process when `JOOBQUI_WORKFLOW_SCHEDULER=true` (off by default; it runs the engine's own scheduler loop, so enabling it on several instances, or next to workers, starts nothing twice: one process holds the lease, and every fire time has one run id). With neither, schedules just wait and `GET /api/v1/workflow-scheduler` shows `leader_alive: false`. These are not the JoobQ `schedulers:` of the YAML, which `./joobqui --worker` fires. The workflow a schedule starts must be registered by some process (a worker's `register`, or the web process's `Server#register`) before the schedule is created.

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

A lapsed licence does not stop a batch: its members are still counted and its callbacks fire; only the two batch routes
answer `402 pro_required`. Batches need a single Redis (no Cluster) and a `noeviction` policy (see "Several instances").

## Several instances and leader leases

Instances of the web process share what matters through PostgreSQL and Redis (the list is under "Several instances" in `frontend/docs/api-contract.md`). Two jobs must run on one instance only, so each instance asks Redis for a lease (`SET NX PX`, 30 seconds, renewed every 10; the value is a random owner, so only the holder can extend or release it):

| Lease | The holder does |
|---|---|
| `joobqui:lease:alerts` | sends alert notifications (every instance evaluates the rules and raises its own alerts, but only the holder sends) |
| `joobqui:lease:retention` | purges the audit log (once a day) |
| `joobqui:lease:siem` | streams the audit log to the SIEM (Enterprise; see "Audit streaming to a SIEM") |
| `joobqui:retention:lease` | purges dead letters and prunes finished workflows (taken for each pass, at most 5 minutes, released when the pass ends; every instance tries it each interval) |
| `joobq_pro:wf:sched:leader` | fires workflow schedules (10 seconds, renewed by the scheduler every second; held by whichever process runs the engine's scheduler: a workflow `Worker`, or the web process with `JOOBQUI_WORKFLOW_SCHEDULER=true`) |

A holder that cannot reach Redis stops acting as leader no later than its lease can have passed to another instance; one that dies is replaced within 30 seconds. An orderly shutdown (SIGINT or SIGTERM) releases the leases, so a restarted instance or its neighbour takes over at once; after a crash or a kill nothing releases them and the next holder waits for them to expire (up to 30 seconds). `JOOBQUI_ALERT_NOTIFICATIONS=off` keeps an instance from taking part. What stays per instance: alert state (what is firing, who acknowledged it: an acknowledgement sent to another instance answers `404`), the telemetry history and the request metrics; if that matters, send console traffic to one instance. Behind a proxy set `JOOBQUI_CLIENT_IP_HEADER`, or the rate limits count the proxy as one client. The SDK gateway needs no affinity either: leases, waits and delayed jobs are in Redis, and every instance's sweeper claims each change atomically, so SDK workers can poll any instance (`deploy/selfhosted.compose.yml` runs `JOOBQUI_SELF_HOSTED_REPLICAS` instances behind `deploy/Caddyfile.selfhosted`; gateway throughput: `bench/BASELINE.md`).

Redis: version 6.2 or newer (the SDK gateway claims a task with `LMOVE`, a 6.2 command; the throttles are Lua scripts that read the clock with `TIME` and write), a `noeviction` or `volatile-*` policy (so a session revocation is not evicted; with Pro batches use `noeviction`: a batch record has an expiry, so a `volatile-*` policy may evict it under memory pressure, and its callbacks with it), one host or a unix socket. Not supported: Sentinel and Cluster. TLS (`REDIS_TLS`, `rediss://`) verifies the certificate chain and the server name: the host (a DNS name, or an IP literal) must match a DNS or IP entry of the certificate's subject alternative names (the common name only when there is no DNS entry), TLS below 1.2 is refused, and no server name (SNI) is sent, so a server that picks its certificate by name needs a default one. `REDIS_CA_FILE` adds authorities to the system's, it does not replace them. `REDIS_TLS_VERIFY=false` turns both checks off and is logged as "NOT verified". Upgrade note: a Redis reached by a name or address its certificate does not list now fails at start (an IP address needs an IP entry): fix the certificate or the host, or set `REDIS_TLS_VERIFY=false` for the time being. Any `REDIS_URL` is applied to JoobQ's own store too (JoobQUI installs a store for it and rebuilds JoobQ's delayed-job scheduler on it); the pool size and timeout come from `REDIS_POOL_SIZE`/`REDIS_POOL_TIMEOUT`, else from the YAML file (200 and 2.0 in `config/joobq.production.yml`), else 500 and 2.0.

## Worker build ids and cancellation scopes

**Build ids.** A joobq-pro worker started with `JOOBQ_PRO_BUILD_ID` (or `build_id:`) names the code it carries, joins a compatibility set (builds whose workers may run each other's runs; a build that names none starts its own set) and reports every 3 seconds (alive for 10). A run is pinned to a set **when it starts** (the workflow's promoted default, or the `build` of the start request) and only workers of that set run its activities; with no default a run is not pinned and any worker runs it. `GET /api/v1/workflow-builds` lists the sets with their live workers, backlog and pinned runs. **A pinned run whose set has no live worker waits**: it is never run by another build (except its compensations, which fall back to the shared queue so a cancel still unwinds), and its workflow `timeout_ms` still applies. `stalled: true` on a set, or `build_status.waiting` on a run, means exactly that: start a worker of the build, or re-pin the run.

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

Both are public and answered before the licence gate, so a lapsed licence still reports health. They return no error text, host or version. `/readyz` runs the checks at most once a second (the verdict is cached 1 s) and bounds each to 500 ms. While the setup wizard runs, `/healthz` is `200` and `/readyz` is `503 {"status":"setup_required"}`. A `--worker` process has no HTTP listener. `/joobq/health/check` keeps working. The probes need no public exposure: a proxy may restrict `/healthz` and `/readyz` (and `/metrics`) to the internal network or the load balancer's own checks.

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

- **Dockerfiles.** Two images, each built from the repository root with the BuildKit secret `github_token` (joobq-pro is private; an optional `proxy_ca` secret adds a CA for the build's downloads). Both start with Node 22 generating the console (`NUXT_APP_BASE_URL=/ui/ NUXT_PUBLIC_MOCK_MODE=false`) and `crystallang/crystal:1.22.2-alpine` building a `--release --static` binary, then copy it into Alpine 3.24 with `TZ=UTC` and `CRYSTAL_ENV=production` (the YAML, the session secret rule and the start-up checks apply), run as the unprivileged UID 10001 (`joobqui`) and declare port 4000 (`PORT` changes it). **`Dockerfile`** is the control plane (`NUXT_CONTROL_PLANE=true`): `src/control.cr` as `/usr/local/bin/joobqui-control-plane` (also `joobqui`), `ENTRYPOINT ["joobqui-control-plane"]` with `CMD ["serve"]`, and a `HEALTHCHECK` that runs `joobqui-control-plane healthcheck`; its `integration` stage (not the default target) is the compose smoke runner. **`Dockerfile.selfhosted`** is the licensed self-hosted server: `src/self_hosted.cr` as `/app/joobqui-selfhosted` (also `./joobqui`), refused at build time unless it trusts only the compiled-in licence keys, with `public/`, `config/` and the console (`public/ui`), `JOOBQUI_DATA_DIR=/data` (a `VOLUME`, mode 0700), `CMD ["./joobqui-selfhosted"]`, and a `HEALTHCHECK` on `GET /healthz`. A queue worker from that image is `./joobqui-selfhosted --worker`, which serves no HTTP: run it with `--no-healthcheck` (or `healthcheck: {disable: true}` in Compose). The demo worker is in neither image.
- **Published images.** CI's `publish-selfhosted-image` job (`.github/workflows/ci.yml`) pushes `Dockerfile.selfhosted` to `ghcr.io/azutoolkit/joobqui-selfhosted` as `:latest`, `:master` and `:sha-<first 12 characters of the commit>` after every green push to master (all other CI jobs passed; skipped when `JOOBQ_PRO_TOKEN` is missing). It logs in with the job's own `GITHUB_TOKEN` (`packages: write`); the image's `org.opencontainers.image.source` label links the package to this repository. Before pushing it checks `version`, user 10001 and the HEALTHCHECK, and boots the image on an empty `/data` until `/joobq/health/check` answers `setup_required`. A tag `vX.Y.Z` publishes `:vX.Y.Z` of both images from `.github/workflows/release-image.yml`. `:latest` follows master, so production deployments pin a `:vX.Y.Z` or `:sha-…` tag (`JOOBQUI_SELF_HOSTED_IMAGE`). A new package starts private: make it public once in its GitHub package settings.
- **fly.toml.** App `joobqui`, region `ewr`, a `web` and a `worker` process, port 8080, `CRYSTAL_ENV=production`, `CRYSTAL_WORKERS=1`, `REDIS_HOST` an Upstash host, `JOOBQUI_CLIENT_IP_HEADER=Fly-Client-IP`, `force_https`, an HTTP check on `/healthz`, 1 GB shared CPU, `min_machines_running = 1`. Secrets (`SESSION_SECRET`, `DATABASE_URL`, `REDIS_PASS`, and whichever of `JOOBQUI_SECRETS_KEY`, `SMTP_*`, `JOOBQUI_OIDC_*` you use) go in `fly secrets set`; `JOOBQUI_PUBLIC_URL` is not secret and goes in `[env]`, not the file. It sets no `JOOBQUI_PUBLIC_URL` (commented) or `SMTP_HOST`, so the production start-up warns that reset mails cannot be sent. The worker runs the YAML schedules and queue jobs (see "Processes"); workflow schedules need `JOOBQUI_WORKFLOW_SCHEDULER=true` on web or your own workflow worker. `fly.toml` sets no `REDIS_TLS`. The Upstash host in it does not resolve from outside Fly's network (checked 2026-10-23: the name was unknown), so whether that endpoint needs TLS is unverified: open the database in the Upstash console and, if its connection string starts with `rediss://`, set `REDIS_TLS=true` (and the port shown there) in `[env]`; if the host name no longer exists, create the database again and update `REDIS_HOST`, `REDIS_PORT` and the `REDIS_PASS` secret.
- **Start-up checks** (`JoobQUI.boot_checks!`, production only): the server refuses to start when `JOOBQUI_REQUIRE_EMAIL_VERIFICATION` is on without mail being ready (`SMTP_HOST`, `SMTP_USERNAME`) and `JOOBQUI_PUBLIC_URL`, and (earlier, from `src/initializers/secret_check.cr`) when `SESSION_SECRET` is missing, shorter than 32 characters or one character repeated. In any environment it stops when `JOOBQUI_MFA_REQUIRED_ROLES` names something that is not a role, when `JOOBQUI_OIDC_ISSUER` is set without the client id, secret and `JOOBQUI_PUBLIC_URL` (or with a role map it cannot read), and when the Redis settings cannot work (an unreadable CA file, TLS asked for on a unix socket, a bad number). It warns, in production, when `JOOBQUI_CLIENT_IP_HEADER` is unset and when mail cannot be sent. With `CRYSTAL_ENV` unset it prints a warning if `FLY_APP_NAME` is set or `DATABASE_URL` is not local.

## Deploying to Render

Render runs two things from `render.yaml` (a Blueprint): the public website (`joobq-website`, a static site built
from `website/`, with the documentation site of `docs/site` at `/docs`, `website/MAINTAINING.md`) and the control plane (`joobqui-control-plane`, the License & Deployment Portal from the root
`Dockerfile`) with its PostgreSQL database (`joobqui-control-db`). Only the self-hosted product is offered: customers
run the console, workers and Redis themselves (`Dockerfile.selfhosted`), so nothing here uses Redis and the portal
never connects to a customer's Redis. Plans: Starter web service and Basic PostgreSQL (about $7 + $6 a month); the
static site is free.

1. **Apply the Blueprint.** Render dashboard > New > Blueprint > `azutoolkit/joobqui`, branch `master` (or this
   branch for a trial). Render asks for the values marked `sync: false`:
   - `JOOBQUI_ENCRYPTION_KEYS`: `echo "primary:$(openssl rand -base64 32)"`. Keep a copy outside Render: losing or
     changing it makes the sealed values unreadable (rotation: put a new `id:key` first, keep the old one after it).
   - `SITE_URL` (website): its public address: `https://www.joobq.io` (www is canonical; the apex
     redirects to it).
   `JOOBQUI_METRICS_TOKEN` is generated by Render; `DATABASE_URL` comes from the database.
2. **Give the build access to joobq-pro.** On `joobqui-control-plane` > Environment, add `GITHUB_TOKEN` (a secret
   environment variable) holding a fine-grained GitHub token, resource owner `azutoolkit`, repository `joobq-pro`,
   Contents: read-only. Render passes service variables to Docker builds as build arguments; the Dockerfile declares
   `GITHUB_TOKEN` in the builder stage only, so it never reaches the deployed image (it is visible in that stage's
   build metadata on Render's builder, which is why `docker build --secret id=github_token,...` stays the preferred
   path elsewhere). A Render Secret File is not mounted as a BuildKit secret, so it does not work for this. The build
   log prints `joobq-pro credentials: build arg` (never the value); `none` means the variable is missing.
3. **Migrations** run as the pre-deploy command (`joobqui-control-plane migrate`) before each new version takes
   traffic; `serve` refuses an outdated schema. If the pre-deploy log shows the usage line instead of
   "Database migrations complete.", Render kept the image's ENTRYPOINT: change the command to `migrate`.
4. **First organization and admin.** In the service's Shell:
   `JOOBQUI_BOOTSTRAP_PASSWORD='<a strong password>' joobqui-control-plane bootstrap <slug> "<Name>" <email> <username>`
   (it prints the organization and account ids).
5. **Check it.** `curl https://<service>.onrender.com/health/ready` answers `{"status":"ready"}` (it is also Render's
   health check); `/metrics` needs `Authorization: Bearer <JOOBQUI_METRICS_TOKEN>`.
6. **Custom domains.** `render.yaml` declares them (`app.joobq.io` for the portal; `joobq.io` and `www.joobq.io` for
   the website), and Render shows the DNS records each needs under the service's Settings > Custom Domains. Once a
   domain resolves and has its certificate, update `SITE_URL` (website) and, once set, `JOOBQUI_PUBLIC_ORIGIN` (portal).

### Portal domain, identity, mail and Stripe (app.joobq.io)

`render.yaml` sets the non-secret values: the custom domain `app.joobq.io`, `JOOBQUI_PUBLIC_ORIGIN` and
`JOOBQUI_AUTH_ISSUER` (both `https://app.joobq.io`), `JOOBQUI_AUTH_MODE=authly`, `JOOBQUI_AUTH_KEY_ID=identity-v2`, the
Secret File paths, `SMTP_PORT=587`, `JOOBQUI_SIGNUP_POLICY=closed`, `JOOBQUI_STRIPE_LIVE_MODE=true` and
`JOOBQUI_BILLING_GRACE_DAYS=7`. The issuer is written into every licence key sold: set it before identity is switched
on and never change it. Do these steps in order, **before** the Blueprint change reaches the service (with Authly on,
`serve` stops at start until the key files and `JOOBQUI_SECRETS_KEY` exist; Render then keeps the previous version):

1. **DNS.** At the `joobq.io` DNS host, a CNAME `app` -> `joobqui-control-plane.onrender.com`. In Render > the service
   > Settings > Custom Domains, check `app.joobq.io` is listed and verified (Render issues its certificate).
2. **Authly keys.** On a trusted machine: `python3 scripts/init-authly-signing.py --directory secrets/authly-v2 --key-id identity-v2`.
   Upload two Secret Files (service > Environment > Secret Files): `signing_key.pem` as `authly_signing_key.pem` and
   `public_keys.json` as `authly_public_keys.json` (Render mounts them under `/etc/secrets/`).
3. **Secrets** (service > Environment): `JOOBQUI_SECRETS_KEY` (`openssl rand -hex 32`) and the SMTP credentials
   `SMTP_HOST`, `SMTP_USERNAME`, `SMTP_PASSWORD`, `SMTP_FROM` from a mail provider (Postmark, SES, Resend...; STARTTLS on
   587), and `JOOBQUI_MAIL_POSTAL_ADDRESS` (the postal address every Portal mail names in its footer: the address the website prints). **Back up** `JOOBQUI_SECRETS_KEY`, `JOOBQUI_ENCRYPTION_KEYS` and the signing PEM outside Render: losing the PEM
   invalidates every licence key sold, losing the other two makes sealed values unreadable.
4. **Client address header.** Set `JOOBQUI_CLIENT_IP_HEADER=CF-Connecting-IP` and prove it with
   `script/probe-client-address` (proven on 2026-11-10: Render's edge answers 403 to a request that carries its own
   `CF-Connecting-IP`, and sends the header on every other request). Do not name `X-Forwarded-For` here: Render appends to
   the value a visitor sends, and a list is read from the right (`JOOBQUI_TRUSTED_PROXIES`, default 1), which only fits a chain you know. Render does not document the header, so run the probe
   again after a change on Render's side; unset, every visitor shares the sign-up and login rate limits.
5. **Check:** `joobqui-control-plane doctor` in the Shell prints `"identity":"configured"`, the issuer, and `billing`;
   `https://app.joobq.io/auth/capabilities` answers `"recovery":true`; the bootstrap admin can sign in.

### Terms acceptance

A customer's acceptance of the Terms of Service and the Privacy Policy is a row of `terms_acceptances` (control-plane
database): the organization, the Terms version, the context, the time (`accepted_at`, the database's clock), and the email
and account given then. No IP address is kept. One row per organization, version and context; a repeat writes nothing. Each
row is audited (`control_audit`, action `terms.accept`, actor `account:<id>` or `stripe`; no address in it). If the account
is deleted its link is cleared and the row stays.

- **`signup`:** `POST /auth/signup` needs `accept_terms: true` (else `422 terms_not_accepted`, JQ-8003, nothing made). The row is
  written in the transaction that creates the account.
- **`checkout`:** with `JOOBQUI_STRIPE_TERMS_CONSENT=true` Checkout shows the Terms checkbox (`consent_collection[terms_of_service]=required`)
  and the `checkout.session.completed` webhook records the acceptance Stripe reports (`consent.terms_of_service` is `accepted`), under the
  version in the session's metadata (`joobqui_terms_version`, set on the session and the subscription either way). A session without
  the checkbox records nothing. The webhook endpoint must send `checkout.session.completed`.
- **Before turning it on:** set the Terms and Privacy URLs in the Stripe Dashboard (Settings > Public details), or Stripe refuses to create
  any Checkout session. The parameter was not run against Stripe by the change that added it: do one test-mode purchase first.
- **The version** is `ControlPlane::TERMS_VERSION` (`src/services/control_plane/terms.cr`), the Terms' effective date; a website test
  fails when it differs from `legalConfig.effectiveDate`. Change both together, only for a change that needs a new acceptance.
  Re-acceptance of a new version is not built.
- **`/auth/accounts` records no acceptance.** That route (open only with `JOOBQUI_SIGNUP_POLICY=open`) makes a person account with no
  organization and no authority, so there is no organization to hold the row (`organization_id` is required). The acceptance of the
  organization that buys is the `signup` row of whoever created it, and the `checkout` row.
- **Checkout sessions open at a deploy.** The checkout idempotency key includes the Terms version and the consent switch, so a retry after
  a change creates a new session while the old one stays payable for up to 24 hours; the old one has no Terms checkbox and records no
  acceptance. Turn `JOOBQUI_STRIPE_TERMS_CONSENT` on in a quiet period.
- **Retention and erasure.** Rows are kept for as long as the organization exists: the organization link has no `ON DELETE` and blocks a
  purge, like `control_audit`. The email stays; erase it on a data-subject request with
  `UPDATE terms_acceptances SET email = NULL WHERE email = '...'` (the proof of acceptance stays, only the address goes; the column allows NULL).
- **Proof for one organization:** `SELECT terms_version, context, email, accepted_at FROM terms_acceptances WHERE organization_id = 'ORG' ORDER BY accepted_at;`

### Stripe

Test mode first (`JOOBQUI_STRIPE_LIVE_MODE=false` with an `sk_test_`/`rk_test_` key; `serve` refuses a mismatch).
In the Stripe dashboard:

- **Products and prices** (lookup keys in brackets), no trial (a $0 invoice is not paid evidence): Pro <!--price:pro.monthly-->$149<!--/price-->/month
  (`pro_monthly`) and <!--price:pro.yearly-->$1,490<!--/price-->/year (`pro_yearly`); Enterprise <!--price:enterprise.yearly-->$9,000<!--/price-->/year, billed annually (`enterprise_yearly`); an extra
  Pro deployment <!--price:pro.extraMonthly-->$75<!--/price-->/month (`pro_extra_deployment_monthly`) and <!--price:pro.extraYearly-->$750<!--/price-->/year (`pro_extra_deployment_yearly`), because
  Stripe bills every item of a subscription on one interval. The extra-deployment prices are never sold in Checkout:
  an operator adds them by hand (below).
- **Webhook endpoint** `https://app.joobq.io/billing/stripe/webhook`, API version `2024-06-20`, events
  `customer.subscription.created`, `customer.subscription.updated`, `customer.subscription.deleted`, `invoice.paid`,
  `invoice.payment_failed`, `charge.refunded`, `charge.dispute.created`, and `checkout.session.completed` (read only to record the
  Terms acceptance, see "Terms acceptance" above).
- **Customer portal:** cancellation at period end only; plan switching only between the Pro monthly and Pro yearly prices (the
  licence follows the plan the paid invoice covers, so a subscription switched to another plan, such as Enterprise, is not licensed
  for it until an invoice for that plan is paid; keep Enterprise out of the portal's switch list), no
  quantity change (an add-on is never changed by the customer). A subscription that carries an add-on is switched
  between monthly and yearly by an operator, with its add-on, in one step: the portal reads mixed intervals as unlicensed; prorations "create prorations"; links to the website's `/terms` and `/privacy` pages (drafts
  pending legal review).
- **Restricted key** (`rk_test_`): write on Customers, Checkout Sessions and Customer portal; read on Subscriptions,
  Invoices, Charges and Disputes.
- **Stripe Tax** on (Checkout sends `automatic_tax`, collects the billing address and tax ids).

The prices `render.yaml` sets (the live Stripe account's, with `JOOBQUI_STRIPE_LIVE_MODE` `true`, since 2026-11-22):

| Plan | Lookup key | Amount | Price id |
|---|---|---|---|
| Pro monthly | `pro_monthly` | <!--price:pro.monthly-->$149<!--/price--> / month | `price_1UZctbDYoUbEa0Xr6BT66K0l` |
| Pro yearly | `pro_yearly` | <!--price:pro.yearly-->$1,490<!--/price--> / year | `price_1UZctbDYoUbEa0XrUQtpaaQU` |
| Enterprise yearly | `enterprise_yearly` | <!--price:enterprise.yearly-->$9,000<!--/price--> / year | `price_1UZd8ODYoUbEa0XrPswjLnRS` |
| Extra deployment monthly | `pro_extra_deployment_monthly` | <!--price:pro.extraMonthly-->$75<!--/price--> / month | `price_1UZd2CDYoUbEa0XrxLBzXffi` |
| Extra deployment yearly | `pro_extra_deployment_yearly` | <!--price:pro.extraYearly-->$750<!--/price--> / year | `price_1UZd2CDYoUbEa0Xrqr4ZgwK3` |

The step-by-step test run (Pro monthly, Pro yearly, one extra deployment, with the expected results) is
`docs/control-plane/stripe-test-runbook.md`. Support and billing cases (extra deployments, Enterprise licences, refunds,
disputes, failed payments, cancellations): `docs/control-plane/support-and-billing-runbook.md`.
Pre-cutover recovery drill on staging (restore, secret and key rotation, revocation, rollback, outages): `docs/runbooks/recovery-drill.md`.

None of the five has a subscription yet. Live mode has its own ids: replace all five when going live.

Then on Render: `JOOBQUI_STRIPE_SECRET_KEY`, `JOOBQUI_STRIPE_WEBHOOK_SECRET`, `JOOBQUI_STRIPE_PRO_MONTHLY_PRICE`,
`JOOBQUI_STRIPE_PRO_YEARLY_PRICE`, `JOOBQUI_STRIPE_ENTERPRISE_YEARLY_PRICE` and, for add-ons,
`JOOBQUI_STRIPE_PRO_EXTRA_DEPLOYMENT_MONTHLY_PRICE` and `..._YEARLY_PRICE`. Billing stays off while the secret key and
prices are empty; `serve` refuses a price used twice, an add-on price without the Pro price of its interval, and an
environment that sets no Pro or Enterprise price. Test a monthly and a yearly Pro purchase with card 4242 4242 4242 4242 (licence
issued), a failed renewal with card ...0341 on a test clock (active for 7 days, then not), a cancellation (access to the
period end) and a refund and a dispute (card ...0259: access ends at once). When it works, set
`JOOBQUI_SIGNUP_POLICY=open` (in `render.yaml`).

**Retiring Starter and Team.** Migration `20261112000002_retire_starter_and_team` runs at the control plane's start and
moves every Starter organization to Pro (one deployment, unlimited seats, no single sign-on) and every Team
organization to Pro with two more extra deployments (so it keeps three deployments, loses single sign-on, and keeps its
soft limit of five instances). A manual licence only changes its tier name. Before deploying it:
- No subscription may still be on a Starter or Team price: those prices are not read, so such a subscription is no longer
  recognised and its organization loses its licence at the next webhook or reconcile. Check first (there were none in
  Stripe test mode): `SELECT tier, count(*) FROM billing_accounts WHERE subscription_id IS NOT NULL AND NOT
  manual_override AND tier IN ('starter','team') GROUP BY 1`.
- A Team customer's entitlement already issued keeps its single-sign-on flag until it expires (at most the paid
  period); the next check-in issues the Pro one.
- A migrated Team organization keeps its three deployments as Pro plus two extras it does not pay for: that is the
  grandfathering (two extras that are not billed). End it with `platform:extra-deployments ORG 0` once the customer
  has an add-on subscription item or has moved on.
- Stop every old instance before the migration runs. Old code writes `tier='team'` or `'starter'` back on any Stripe
  event. `migrate` applies pending versions only and never re-runs this applied one, so after old code wrote tiers back
  you fix the rows in `psql`. **First find out which body ran here:**
  `SELECT count(*) FROM control_audit WHERE action='migration.retire_team'`.
  - **Markers exist** (the migration ran with the current body): the Team grant is made once per organization, marked by
    an audit row (actor `migration`; list them with `SELECT organization_id, created_at FROM control_audit WHERE
    action='migration.retire_team'`), and a Team row that already has one only becomes Pro again without new extras. The
    statements below are then safe to run again (a manual Team row was only renamed).
  - **No markers although the migration is recorded as applied** (`SELECT version FROM cql_schema_migrations WHERE
    version=20261112000002`): it ran with the earlier body, which wrote no markers. Do NOT run the statements below: a
    Team organization that old code wrote back would get its two extras a second time. Run only this tier correction,
    which grants nothing, and look at each organization's extras by hand (`platform:extra-deployments ORG N`):
    ```sql
    BEGIN;
    UPDATE billing_accounts SET tier='pro', max_users=0, sso_allowed=false, max_deployments=1 + extra_deployments
      WHERE lower(btrim(tier)) IN ('team','starter');
    COMMIT;
    ```
    (Which organizations were Team can no longer be read once they are Pro. If you want the markers for them, insert one
    row per organization you know was migrated, with the same action and actor as above, and then the statements below
    become safe.)
  - The statements, for a database with markers or one that has not run the migration yet:
  ```sql
  BEGIN;
  UPDATE billing_accounts SET max_instances=COALESCE(max_instances, 5) WHERE lower(btrim(tier))='team';
  UPDATE billing_accounts SET tier='pro' WHERE lower(btrim(tier)) IN ('starter','team') AND manual_override;
  WITH granted AS (INSERT INTO control_audit(organization_id, actor, action, outcome)
      SELECT b.organization_id, 'migration', 'migration.retire_team', 'success' FROM billing_accounts b
      WHERE lower(btrim(b.tier))='team' AND NOT EXISTS (SELECT 1 FROM control_audit a
        WHERE a.organization_id=b.organization_id AND a.action='migration.retire_team') RETURNING organization_id)
  UPDATE billing_accounts SET tier='pro', max_users=0, sso_allowed=false,
    extra_deployments=CASE WHEN organization_id IN (SELECT organization_id FROM granted) THEN LEAST(extra_deployments + 2, 100) ELSE extra_deployments END,
    max_deployments=1 + CASE WHEN organization_id IN (SELECT organization_id FROM granted) THEN LEAST(extra_deployments + 2, 100) ELSE extra_deployments END
    WHERE lower(btrim(tier))='team';
  UPDATE billing_accounts SET tier='pro', max_users=0, max_deployments=1 + extra_deployments, sso_allowed=false WHERE lower(btrim(tier))='starter';
  COMMIT;
  ```
- The migration cannot be undone by `down`: the rows stay Pro.

**Extra deployments (Pro, added by hand).** A Pro licence covers one deployment (every connected server counts, staging included). For each extra one:
1. Set the matching `JOOBQUI_STRIPE_PRO_EXTRA_DEPLOYMENT_*_PRICE` variable first: an add-on whose price is not
   configured is an unknown item and the subscription would license nothing. In the Stripe dashboard, add the *extra deployment* price (`pro_extra_deployment_monthly` for a monthly
   subscription, `pro_extra_deployment_yearly` for a yearly one: Stripe bills every item of a subscription on one
   interval) to the customer's subscription, at a quantity equal to the number of extra deployments. The portal reads
   a subscription with one Pro item plus add-on items of the same interval at quantity 1 to 100 as licensed; an unknown
   item, a second Pro item or an add-on of the other interval licenses nothing.
2. Run `joobqui-control-plane platform:extra-deployments ORG_UUID N` with the same number. It raises that
   organization's server slots to the tier's plus N and writes an audit row (`platform.extra_deployments`, `old->new`).
   Only Pro takes extras (Enterprise beyond its 100 is a custom quote: `platform:grant-license` or the platform
   override), and a manual licence is refused. There is no product cap: a customer gets as many extras as they ask for
   (decided 2026-11-19). N goes up to 100, a technical ceiling shared with the database check and the add-on quantity the
   portal reads (1 to 100); a larger N is refused with `invalid_extra_deployments` (422), and beyond 100 is a custom quote
   (`platform:grant-license` or the platform override). The number is not read from Stripe: keep the two in step.
3. The grant survives renewals, plan switches within Pro and a cancelled subscription; run the command with `0` to
   remove it when the add-on ends. For a tier other than Pro the command accepts only `0`.
4. Extras ride only on Pro. When a subscription moves to Enterprise, the next Stripe event or re-read clears them:
   `extra_deployments` becomes 0, `max_deployments` exactly Enterprise's 100, and one `platform.extra_deployments` audit
   row (actor `stripe`, outcome `n->0`) is written; nothing is written when there were none. An Enterprise customer
   who needs more than 10 gets a custom quote, a deliberate separate arrangement (the platform override), not an extras grant.

The failed-payment grace (`JOOBQUI_BILLING_GRACE_DAYS`, counted from the start of the unpaid period), refunds and
disputes work the same for a yearly subscription and for one with an add-on item.

**Going live:** repeat the dashboard steps in live mode, replace the Stripe values with live ones and set
`JOOBQUI_STRIPE_LIVE_MODE=true`, remove test-mode customers from the database (their `cus_` ids do not exist in live
mode: `platform:clear-override` / `billing:attach-customer`, or delete the test organizations), then make one real
purchase and refund it.

Maintenance re-reads every subscription whose Stripe evidence is older than 6 hours, so a missed webhook cannot keep
a cancelled licence active. Manual grants (`bootstrap`, `platform:grant-license`, the platform console) carry a
`manual:<organization>` placeholder instead of a Stripe customer; `platform:clear-override ORG` ends one and
`billing:attach-customer ORG cus_...` attaches a customer billed outside Checkout.
Pushes to the Blueprint branch redeploy each service only when its `buildFilter` paths change.

## Connecting servers, copy signals and limits (portal)

- **Device code.** `POST /v1/licensing/device/authorize` (public; 600 valid requests a minute and 5000 pending in all; per
  caller only when `JOOBQUI_CLIENT_IP_HEADER` names the caller: 10 a minute and 20 pending per address, never a proxy's
  shared address; without it at most 5 pending per server address, and a request its server never polls expires after
  2 minutes)
  hands a server a device code (it keeps it) and a user code (`XXXX-XXXX`, 10 minutes, single use); an org admin, signed
  in themselves (no environment-scoped token, no machine client), looks it up (`POST /v1/licensing/device/lookup`, so the
  code is never in a URL) and approves or denies it on `/ui/connect` (lookups and decisions: 10 a minute per account, 30
  per address); the server polls `POST /v1/licensing/device/token`
  (RFC 8628 answers: `authorization_pending`, `slow_down`, `access_denied`, `expired_token`, `invalid_grant`). The
  deployment is registered or reconnected only when the server collects its licence; an approval never redeemed takes no
  slot and rotates nothing. Rows are purged an hour after they expire.
- **Enrollment tokens** (`/v1/licensing/enrollment-tokens`, org admin, audited): hash-only, 1 to 168 hours, 1 to 10 uses,
  optionally one allowed address, revocable. `POST /v1/licensing/enroll` (public, 10 a minute per address) spends one
  use in the same transaction that connects the deployment; a refused connection spends nothing. A token can only
  register a server of its organization (it signs nobody in and reads nothing); it replaces the credentials of a running
  server only when it was made for that server's address. The server must send its installation key. Replicas of one
  server must share its data volume (one licence, one installation key); started apart, each would enroll as a new server
  or replace the other's credentials.
- **Redemptions refresh billing.** The token and device-code redemptions are public and happen long after an admin acted:
  they re-read the organization's Stripe evidence first, and connect when the subscription is active, paid and not on
  hold, as a check-in does (no 90-second freshness rule).
- **Notices.** With `SMTP_HOST` set, every connect, reconnect, enrollment by token and token creation is mailed to all
  admins of the organization (server name, address, requesting address, time, who approved it, a link to the licensing
  page). Best effort: a mail failure is logged as `licence_notice_delivery_failed` (no addresses) and fails nothing.
- **Installation key.** A server connected by this version keeps an Ed25519 key in its bootstrap file and the portal
  stores the public half: its check-ins (`/v1/licensing/heartbeat`, `/self/disable`) must then be signed
  (`X-JoobQ-Timestamp`, `X-JoobQ-Nonce`, `X-JoobQ-Signature`; 5 minutes either way of the portal's clock, nonces kept per
  deployment). A refused signature answers `401 signature_required | signature_invalid | signature_replayed |
  signature_clock_skew`; the server follows the portal's `Date` once on a clock skew. Servers connected by an older
  version have no key and keep checking in with the secret alone until an admin disables them on the licensing page and they connect again (a reconnect that adds a key to an active deployment is refused like any other key change). This protects a deployment secret
  that leaked on its own (logs, Redis or its backups, environment dumps) from being used for check-ins; a full copy of
  `/data` copies the key too. Only the heartbeat and self-disable are signed: the deployment secret alone still
  authenticates the server at `/oauth/token` and `/oauth/introspect` (sign-in of its users), so a leaked secret must still
  be replaced by reconnecting the server. A server can disconnect itself with `joobqui-selfhosted disconnect --yes` (`--force` also removes the local licence
  when the portal answers 401 or 404, and says so).
  A server with a key is never moved back to the secret alone (a reconnect without a key answers
  `422 installation_key_required`), and an active deployment never swaps its key: a reconnect with another key answers
  `409 installation_key_mismatch` and the approved code is spent, so it cannot replace a running server later either. To move a server to a new key (a lost data
  volume), an admin disables the old deployment on the licensing page first; the same key reconnects as before.
- **Copy signals.** Each check-in counts the deployment's distinct installations of the last hour (the instance id is a
  random id saved once in the bootstrap file, so restarts and replicas sharing the volume are one installation;
  `--worker` processes do not check in) and its source networks (IPv4 /24, IPv6 /48). Above the licence's soft instance
  limit (pro 2, enterprise unlimited; `platform:instance-limit ORG N|default` or
  `PATCH /v1/platform/organizations/:id/instance-limit`) on two check-ins in a row, the deployment is flagged on the
  organization's licensing page and the org and platform admins are mailed, at most once a day per deployment. More
  than one network is shown as a weak signal and never mailed (one installation can use IPv4 and IPv6). The
  check-in is never refused. By default the Pro key is withheld from instances above the limit, from the second
  check-in in a row that sees it, so a restart never trips it (the licence still renews): raise the limit of a customer
  with many replicas (`platform:instance-limit ORG N`). `JOOBQUI_INSTANCE_LIMIT_ENFORCE=false` turns the withholding off and leaves the flag and the mail.
- **Limit the public connect routes at the proxy too** (`/v1/licensing/device/authorize`, `/device/token`,
  `/v1/licensing/enroll`, per client address): nginx and Caddy examples are in
  [docs/control-plane/deployment.md](docs/control-plane/deployment.md#rate-limits-in-front-of-the-public-connect-routes).
- **Rate limits on the public connect routes** charge only requests that fail (an unknown token or device code, a
  malformed body): to the caller's address when `JOOBQUI_CLIENT_IP_HEADER` names it, and to a global failure bucket
  (device token 3000, enroll 300 a minute); valid calls pass under generous global ceilings. **Set
  `JOOBQUI_CLIENT_IP_HEADER` in production.** Without it the portal cannot tell callers apart, so the remaining tradeoff
  is: a flood of garbage can spend the global failure bucket (failing requests then get 429, valid ones still pass), and
  one source can hold the 5 pending requests of one server address (that server then waits up to 2 minutes for them to
  expire); the approval page shows "not available" instead of the requester's address.
- **Rate limits** are per client address (`JOOBQUI_CLIENT_IP_HEADER`). `/oauth/token` (300 a minute) and
  `/oauth/introspect` (6000 a minute) count an authenticated call against its client id only, and a failed
  authentication against the caller's address (60 a minute): a flood, or everyone behind one proxy address, cannot
  429 a deployment. In production the portal warns at start-up when `JOOBQUI_CLIENT_IP_HEADER` is unset.
- **Pro keys** last `JOOBQUI_PRO_KEY_TTL_DAYS` (default 8: the 7-day grace plus one), capped at the paid period plus grace.
  Release note: this was 30 days; a Pro install that cannot reach the portal (offline, air-gapped) now loses Pro after
  8 days instead of 30. Set a longer per-organization lifetime (`platform:pro-key-ttl`) for such customers.
- **Upgrading from the redirect connect.** Already connected servers keep working untouched (same licence, Basic
  check-ins). The old `/v1/licensing/enrollments*` routes and the server's `/api/v1/license/connect/callback` are gone:
  a server of an older version that is not connected yet must be upgraded before it can connect. The table
  `licensed_enrollment_codes` is kept, unused, so replicas of the previous release keep working during a rolling deploy;
  a later migration drops it.

## Monitoring and alerting for the portal

This is the hosted portal on Render (`joobqui-control-plane`, its database `joobqui-control-db`, the website
`joobq-website`; `render.yaml`). A customer's own server is watched with "Metrics and what to watch". Every licensed
server checks in every 15 minutes (`DeploymentVerifier#start_background_heartbeat!`), so a portal outage nobody notices
becomes a customer outage (below). `[OWNER: ...]` marks what only the owner can decide or measure; nothing in this
section is a measured number.

**What the portal exposes today** (read from the code, not from a running portal):
- `GET /health/live`: `200 {"status":"alive"}` while the process answers (the image's `HEALTHCHECK` runs
  `joobqui-control-plane healthcheck`, which calls it).
- `GET /health/ready`: `200 {"status":"ready"}`, or `503 {"status":"unavailable"}` when PostgreSQL does not answer or the
  schema is not current (`PostgresReadiness`: `Migrations.ready?`, any error counts as not ready). It is Render's health
  check (`healthCheckPath`). The portal uses no Redis, so readiness has nothing else to check.
- `GET /metrics` (`Authorization: Bearer <JOOBQUI_METRICS_TOKEN>`, or an Authly machine client with `metrics:read`): one
  gauge, `joobqui_control_ready` (1 or 0, the same test as readiness). There are no request, check-in or webhook counters.
- Logs, one JSON object per line. `serve` logs at `LOG_LEVEL` (default `warn`) as `{"time","level","event"}`; the request
  log (`JOOBQUI_REQUEST_LOG`, default `warn`) writes `{"time","level","event":"http_request","request_id","status","duration_ms"}`
  at `error` for every 5xx and at `warn` for 4xx other than 404 and for requests slower than `JOOBQUI_SLOW_REQUEST_MS`
  (2000). It carries **no path** on purpose; Render's own HTTP request log has the path and the status.
- `joobqui-control-plane doctor` (Render Shell): one JSON line `{"configuration":"valid","postgres":"reachable","schema":
  "current"|"migration_required","identity":…,"issuer":…,"billing":"live"|"test"|"disabled","tiers":…,"signup":…}`, exit 0
  only with a current schema. A missing or unreadable secret is one line on stderr, `{"event":"configuration_error",
  "message":"Missing JOOBQUI_AUTH_SIGNING_KEY"}` (or `Cannot read JOOBQUI_AUTH_SIGNING_KEY_FILE`, `Missing
  JOOBQUI_ENCRYPTION_KEYS or JOOBQUI_ENCRYPTION_KEYS_FILE`, `Active signing key is not in verification key ring`), exit 1;
  a database it cannot reach is `{"event":"operation_failed",…}`, exit 1. It reads the identity key files, the encryption
  key ring, the metrics token and the Stripe configuration. It does **not** read `JOOBQUI_SECRETS_KEY` or the Pro signing
  key.

**The alerts.** Each is tied to the signal that exists; a threshold is the owner's to set once a baseline has been seen.

| Alert | Signal today | Fires when |
|---|---|---|
| Portal down | `.github/workflows/portal-uptime.yml` asks `https://app.joobq.io/health/ready` (expects `200` and `"ready"`) every 15 minutes; an external uptime check when one exists | The workflow: three failed tries 30 seconds apart. It checks from one place and GitHub can start it late, so it is a stopgap. An external monitor: `[OWNER: N failed checks in a row, every M minutes, from at least two regions]` |
| Website down | The same workflow asks `https://joobq.io` (following the redirect to `https://www.joobq.io`) | The same rule |
| Readiness failing / database unreachable | `/health/ready` answers `503` while `/health/live` answers `200`; `joobqui_control_ready` is `0`; Render marks the health check failed | `[OWNER: duration]`. Redis: not applicable, the portal has none |
| 5xx rate | Log lines `"event":"http_request"` with `"level":"error"` (status 500 to 599) in the portal's stdout; Render's HTTP request log and metrics by status | `[OWNER: rate or count per window]`, computed in the log store (no counter exists) |
| Stripe webhook deliveries failing | Stripe dashboard, the webhook endpoint `https://app.joobq.io/billing/stripe/webhook`: failed deliveries. Portal side: Render's request log for `POST /billing/stripe/webhook` with a status other than 2xx (`503` when Stripe is not configured or did not answer; Stripe then sends the event again), and `control_audit` rows `action = 'billing.verification'`, `outcome = 'unavailable'` | Any failed delivery `[OWNER: or N in a window]`. `[OWNER: confirm the Stripe account notifies the on-call address about a failing endpoint]` |
| Maintenance re-read not running | No log line on success (`Billing#reconcile_stale` returns a count nobody logs). Failures: `{"level":"warn","event":"billing_reconcile_unavailable"}` (for one subscription, Stripe did not answer, or its evidence named another customer) and, on stderr, `{"event":"maintenance_failed","error_type":…}`. The one positive check is a query (below) | The staleness query returns more than 0 for `[OWNER: duration]`, or `maintenance_failed` appears |
| Check-in error rate | No counter or per-code log. Render's request log for `POST /v1/licensing/heartbeat` by status (`401 signature_*`, `402`, `429`, `5xx`); and the query on `licensed_deployments.last_heartbeat_at` (below) | `[OWNER: share of non-2xx check-ins]`, or the count of silent deployments jumps for many organizations at once (one silent server is a customer's own outage) |
| Certificate expiry | The same workflow, once a day (Render issues and renews the certificates) | Fewer than 15 days left on `app.joobq.io`, `joobq.io` or `www.joobq.io` |
| Signing key or secret file missing at start | `serve` stops with the `configuration_error` line above (also `Missing JOOBQUI_SECRETS_KEY`), or with `{"event":"licensing_configuration_error","code":…}` on stderr (a licensing or billing setting it refuses); Render keeps the previous version and marks the deploy failed. On a live Stripe key the start also stops (`Not ready to take payments on a live Stripe key: …`) without a usable Pro signing key, `SMTP_HOST`, `SMTP_FROM` or `JOOBQUI_MAIL_POSTAL_ADDRESS`. On a test key or without billing the Pro key does not stop the start: `{"level":"error","event":"Pro signing key unusable (unreadable_pro_signing_key); Pro tokens will not be issued"}` (`pro_signing_key_required` when the variable is unset, `invalid_pro_signing_key` for a bad PEM) | Any deploy failure (`[OWNER: confirm Render's deploy-failure notification goes to the on-call address]`); any line containing `Pro tokens will not be issued` |
| Backup failed or too old | `portal-backup.yml` fails; `portal-uptime.yml` checks the newest successful run once a day (see "Backups and recovery for the portal") | The backup run fails, or the newest successful one is older than 36 hours |

The two queries (run read-only against the portal database, on a schedule `[OWNER: where they run]`):

```sql
-- Subscriptions the maintenance pass should have re-read (it reads up to 20 a minute older than 6 hours): normally 0.
SELECT count(*) FROM billing_accounts
 WHERE subscription_id IS NOT NULL AND NOT manual_override
   AND (verified_at IS NULL OR verified_at < now() - interval '7 hours');
-- Enabled deployments that missed about three check-ins (15 minutes each), against all enabled ones.
SELECT count(*) FILTER (WHERE last_heartbeat_at < now() - interval '45 minutes') AS silent, count(*) AS enabled
  FROM licensed_deployments WHERE disabled_at IS NULL AND last_heartbeat_at IS NOT NULL;
```

**Logs that outlive a restart.** Render keeps the service's logs for `[OWNER: retention on the current plan]`. Stream them
to `[OWNER: log provider]` (Render's log streams) and keep them `[OWNER: days]`; the alerts on log lines above run there.
Scrape `/metrics` from `[OWNER: metrics provider]` with the token Render generated.

**How the workflow's alerts arrive.** A failed scheduled run notifies the GitHub user who last changed the workflow's
schedule: by email, and as a push notification with the GitHub mobile app installed (GitHub > Settings >
Notifications > Actions, "Only notify for failed workflows"). Start the workflow by hand once (Actions > Portal uptime >
Run workflow) to see it pass, and check the notification arrives the first time it fails. Deploys are a second
signal: Render mails a failed deploy to the workspace (`notifyOnFail`). The portal deploys a master commit only after
its GitHub checks pass (`autoDeployTrigger: checksPass` in `render.yaml`), so a red CI stops deploys: fix CI, or
deploy by hand from the service's Render page when a fix cannot wait.

**Who answers.** Paged: `[OWNER: primary, secondary]`, by `[OWNER: email and phone, through which tool]`. Response target:
`[OWNER: time to acknowledge]` and `[OWNER: time to first status page post]`, around the clock or `[OWNER: hours]`. Set the
targets from what the customer impact allows (below): a portal outage costs customers nothing for hours, so the target
is about telling them, then restoring before a restarted server or the 7 days bite. Incidents follow
`docs/runbooks/incident-template.md` (under the git-ignored `docs/`, force-added with `git add -f` like
`recovery-drill.md` and `stripe-billing-test-mode.md`).

**What a portal outage does to customers** (`src/services/licensing/client.cr`, `src/handlers/licensed_gate.cr`):
- Workers keep running. The SDK gateway (`/api/v1/sdk/*`) never asks the licence, only `JOOBQUI_SDK_TOKEN`; `--worker`
  processes do not check in; JoobQ Core needs no key.
- The console keeps working for up to 7 days (`GRACE_WINDOW`) after the server's last successful check-in, while the
  paid period lasts; after that console calls and `/metrics` answer `402 paid_license_required` until a check-in succeeds.
- Pro features (workflows, batches, rate limits) run on the Pro key the server already has, which lasts
  `JOOBQUI_PRO_KEY_TTL_DAYS` (8 by default) from its last renewal, capped at the paid period plus grace.
  After its expiry a paid key is honoured 7 more days (joobq-pro's `Grace` standing, restarts included, a warning at
  each start); then it has lapsed: runs in flight, signals, reads, rate limits, unique jobs and timeouts keep working,
  new Pro work answers `402 pro_required` and workflow schedules do not fire (`spec/api/pro_enforcement_spec.cr`). An
  unpaid licence (a `402` at check-in) keeps the key, so it runs out the same way; a disabled deployment or refused
  credentials (`403`, `401`) and a check-in that brings no key drop it at once (`clear_pro_token!` in
  `src/services/licensing/client.cr`). Capabilities (`pro`, `pro_lapsed`) are computed when the web process starts.
- **A server restarted during the outage has no grace.** The time of the last successful check-in is kept in the
  process's memory only, so a fresh process whose first check-in fails locks its console at once (its workers still
  run). Tell customers not to restart their console servers during a portal outage.
- "Sign in with JoobQ" and connecting a new server need the portal; a local session already signed in keeps working.

### Alert catalogue

The table above says which signal each alert reads; this one is what to type into the monitor or the log store. `Seen`
is what the code exposes today: **yes** (a direct signal), **proxy** (an indirect one: a request log or a query), **no**
(nothing: see "Gaps"). Severity and who is paged are the owner's (`[OWNER: severity scale]` is the one in
`docs/runbooks/incident-template.md`); nothing here names a person.

| ID | Alert | Condition (copy this) | Source | Seen | Severity | Paged |
|---|---|---|---|---|---|---|
| P1 | Portal down | `GET https://app.joobq.io/health/ready`, expect `200` and body containing `"ready"`; fail after `[OWNER: N]` in a row at `[OWNER: M]` minutes, from `[OWNER: 2 or more regions]` | uptime monitor | yes | `[OWNER: decide]` <!-- OWNER: decide --> | `[OWNER: decide]` <!-- OWNER: decide --> |
| P2 | Website down | `GET https://joobq.io`, follow redirects, expect `200` | uptime monitor | yes | `[OWNER: decide]` <!-- OWNER: decide --> | `[OWNER: decide]` <!-- OWNER: decide --> |
| P3 | Readiness failing (database unreachable) | `GET https://app.joobq.io/health/live` is `200` while `/health/ready` is `503` (body `"unavailable"`) for `[OWNER: duration]`; or `joobqui_control_ready == 0` | a second uptime check on `/health/live` (the two together tell "process up, database not" from "portal down"); `/metrics` | yes | `[OWNER: decide]` <!-- OWNER: decide --> | `[OWNER: decide]` <!-- OWNER: decide --> |
| P4 | Redis unreachable | Not applicable: the portal has no Redis (`render.yaml`). A customer's Redis is the customer's | none | n/a | none | none |
| P5 | 5xx rate | In the log store: `event = "http_request" AND level = "error"` (the request log writes this line for every 5xx and nothing else at `error`), count per `[OWNER: window]` above `[OWNER: count or share]`. Render's own HTTP request log and metrics give the rate by status and path | log store, Render | proxy | `[OWNER: decide]` <!-- OWNER: decide --> | `[OWNER: decide]` <!-- OWNER: decide --> |
| P6 | Stripe webhook deliveries failing | Stripe dashboard, Developers, Webhooks, the endpoint `https://app.joobq.io/billing/stripe/webhook`: any failed delivery; and `SELECT count(*) FROM control_audit WHERE action = 'billing.verification' AND outcome = 'unavailable' AND created_at > now() - interval '1 hour'` above `[OWNER: count]` | Stripe, a scheduled query | yes (Stripe), proxy (the portal) | `[OWNER: decide]` <!-- OWNER: decide --> | `[OWNER: decide]` <!-- OWNER: decide --> |
| P7 | Maintenance re-read not running (6 h) | The staleness query (above) returns more than `0` for `[OWNER: duration]`; its 7 hour margin is the 6 hour age plus one hour. Also any log line with `"event":"maintenance_failed"` (stderr) | a scheduled query, log store | proxy | `[OWNER: decide]` <!-- OWNER: decide --> | `[OWNER: decide]` <!-- OWNER: decide --> |
| P8 | Check-in error rate | Render's request log for `POST /v1/licensing/heartbeat`: share of non-2xx above `[OWNER: share]` for `[OWNER: duration]`; or the silent-deployments query (above) where `silent` is more than `[OWNER: share]` of `enabled` | Render, a scheduled query | proxy | `[OWNER: decide]` <!-- OWNER: decide --> | `[OWNER: decide]` <!-- OWNER: decide --> |
| P9 | Certificate expiry | The uptime monitor's certificate check on `app.joobq.io`, `joobq.io` and `www.joobq.io`: fewer than `[OWNER: days]` left | uptime monitor | yes (external only) | `[OWNER: decide]` <!-- OWNER: decide --> | `[OWNER: decide]` <!-- OWNER: decide --> |
| P10 | Signing key or secret missing at start | A failed deploy on Render (the previous version keeps serving), or a log line matching `configuration_error` or `licensing_configuration_error`; and a line containing `Pro tokens will not be issued` (the Pro key does not stop the start). By hand after each secret change: `joobqui-control-plane doctor` in the Render Shell must exit `0` | Render deploy notification, log store | proxy | `[OWNER: decide]` <!-- OWNER: decide --> | `[OWNER: decide]` <!-- OWNER: decide --> |
| P11 | Backup failed or too old | See "Backups and recovery for the portal" | `[OWNER: where]` | no | `[OWNER: decide]` <!-- OWNER: decide --> | `[OWNER: decide]` <!-- OWNER: decide --> |

Not observable today, so only a proxy exists (listed in "Gaps"): a counter of 5xx (P5), of check-ins by outcome (P8),
of webhook outcomes (P6), the last success of the maintenance pass (P7), `doctor` run on a schedule and its coverage of
`JOOBQUI_SECRETS_KEY` and the Pro key (P10). Do not scrape a metric by those names: none exists.

### Gaps

No signal exists today for these; each needs code or a scheduled job before its alert can be more than a proxy:
- **Maintenance re-read:** no line or metric says a pass ran; only the staleness query, which nothing runs on a schedule.
- **Check-in error rate:** no counter and no log by route or code; only Render's request log and the silent-deployments query.
- **5xx rate:** no counter on `/metrics` (only `joobqui_control_ready`), and the app's request log has no path.
- **Stripe webhooks:** nothing in the portal's own log names the webhook route; Stripe's dashboard is the primary signal.
- **Missing secrets:** `doctor` does not check `JOOBQUI_SECRETS_KEY` or the Pro signing key, and nothing runs `doctor`
  on a schedule; a failed deploy is visible only through Render.
- **Certificate expiry** and **backup age**: nothing in this repository; external checks only.
- **Grace across a restart:** a customer server restarted during an outage has no grace (it is held in memory), which
  weakens the "7 days" promise.
- **Status page:** none exists yet, and neither the website footer nor the Terms link to one.

**Proposed follow-ups (not implemented; each is a code change with its own spec, none is needed to go live).** In order of
what they would replace:
1. *Maintenance last success* (P7): `Maintenance#start` (`src/services/control_plane/maintenance.cr`) records the time of
   each pass that ends without an exception and `MetricsEndpoint#call` (`src/endpoints/control_plane/health_endpoint.cr`)
   prints it as a gauge, so the alert reads "no pass for 15 minutes" instead of running a query. `Billing#reconcile_stale`
   (`src/services/licensing/billing.cr`) already returns how many subscriptions it re-read; it could be logged when above 0.
2. *Request counters by class of status* (P5, P8): `RequestLog#call` (`src/handlers/control_plane/http.cr`) knows the status of
   every request; a counter per status class (no path, no label with an id) on `/metrics` removes the dependency on
   Render's request log. A per-route counter for `POST /v1/licensing/heartbeat` and `POST /billing/stripe/webhook` needs the
   route name there, which the log deliberately omits.
3. *`doctor` coverage* (P10): the private `doctor` in `src/cli/control_plane_cli.cr` could read `JOOBQUI_SECRETS_KEY` and the
   Pro signing key, and run as a Render cron job whose failure notifies.
4. *Webhook outcome line* (P6): one log line per verified or refused webhook (outcome code only) next to the
   `billing.verification` audit row written in `Ledger` (`src/services/licensing/ledger.cr`).
5. *Grace across a restart*: persist the time of the last successful check-in (today in the process's memory in
   `src/services/licensing/client.cr`), so a restart during an outage keeps its grace.

### Status page

A public status page at `[OWNER: address, provider]`, linked from the website footer and the Terms (both a later website
change), fed by `[OWNER: the uptime checks above, or by hand]`. Components:

| Component | What it means for a customer | Checked by |
|---|---|---|
| Portal API | Check-ins, licence renewals, the portal console | `https://app.joobq.io/health/ready` |
| Sign-in | Signing in to the portal and "Sign in with JoobQ" on customer servers | `https://app.joobq.io/auth/capabilities` answers `200`, or by hand |
| Licence check-in | Servers renewing their licence and Pro key | The check-in query above, by hand |
| Stripe webhooks | New purchases, renewals and cancellations reaching licences | The Stripe dashboard, by hand |
| Website | `www.joobq.io` and the documentation | `https://joobq.io` |

Wording, to adapt per incident:
- **Investigating:** "The JoobQ portal is not answering for some customers. Your servers and workers keep running: jobs
  are not affected, and a server that checked in before the outage keeps its console for up to 7 days. Do not restart
  your console servers until this is resolved. Next update by `[time]`."
- **Identified / Monitoring:** "We found the cause (`[one line]`) and are restoring the portal. `[What still does not
  work: sign-in, new purchases, connecting new servers.]` Next update by `[time]`."
- **Resolved:** "The portal is back since `[time UTC]`. Servers renew at their next check-in (within 15 minutes, or at
  once with `./joobqui license:refresh`). `[If purchases or renewals were delayed: what happens to them.]`"

**States.** An incident moves through *Investigating*, *Identified*, *Monitoring*, *Resolved* (the wording above); work
announced ahead is *Scheduled maintenance*, then *In progress*, then *Completed*. Each component shows *Operational*,
*Degraded performance*, *Partial outage* or *Major outage*, whichever names the provider offers. Use *Partial outage*
when some customers are hit (one component, or some servers), *Major outage* when the portal answers nobody. Never
publish a number you have not measured (customers affected, minutes down) while the incident is open.

Per component, add one sentence to the first post (all keep the "workers keep running" sentence):
- **Licence check-in:** "Servers may fail to renew their licence. A console that checked in before keeps working for up
  to 7 days."
- **Stripe webhooks:** "Purchases and renewals are being processed late. Licences update when they arrive; nobody loses
  access because of the delay."
- **Sign-in:** "Signing in to the portal and 'Sign in with JoobQ' fail. Servers already signed in are not affected."
- **Website:** "The website and the documentation are not answering. The portal and your servers are not affected."
- **Scheduled maintenance:** "On `[date, window UTC]` the portal will be unavailable for up to `[OWNER: measured
  duration]`. Servers and workers keep running; do not restart console servers during the window."

**Links.** Footer (`site.footer` in `website/src/data/site.config.ts`), column `[OWNER: which]`, link text `System
status`, to `[OWNER: status page address]`. Terms (`website/src/legal/terms-of-service.md`, section 10, next to
Support; a legal text, so change it through `website/LEGAL_REVIEW.md`): "Current and past incidents are published at
[System status](`[OWNER: address]`)." The Terms already say there is no uptime guarantee and no service credits; the
status page states facts and promises nothing, and its text must not say otherwise.

### Owner checklist

Everything below needs an account the code cannot reach. Fill the blanks once; the rest is decided above.

- [ ] **Uptime monitor** (any provider that checks from two or more regions, keyword matching, certificate expiry, and
  email plus phone or SMS). Account: `<owner to fill>`. Create:
  - `https://app.joobq.io/health/ready`: method `GET`, expect status `200`, keyword `"ready"`, interval
    `<owner to fill>`, down after `<owner to fill>` failures in a row (P1, P3).
  - `https://app.joobq.io/health/live`: method `GET`, expect `200`, same interval (P3: lets a page say "database" or "portal").
  - `https://joobq.io`: method `GET`, follow redirects, expect `200` (P2).
  - Certificate expiry on `app.joobq.io`, `joobq.io`, `www.joobq.io`, warn at `<owner to fill>` days (P9).
  - Recipients: `<owner to fill>` (email), `<owner to fill>` (phone). Who is paged and in what order: `<!-- OWNER: decide -->`.
- [ ] **Logs that outlive a restart:** Render log stream to `<owner to fill>` (service `joobqui-control-plane`); retention
  `<owner to fill>`. Then create the alerts P5, P7 (`maintenance_failed`), P10 (`configuration_error`,
  `licensing_configuration_error`, `Pro tokens will not be issued`) on the lines in the catalogue.
- [ ] **Metrics:** scrape `https://app.joobq.io/metrics` with `Authorization: Bearer <JOOBQUI_METRICS_TOKEN>` (the
  value Render generated) into `<owner to fill>`; the only series is `joobqui_control_ready`; alert when it is `0`.
- [ ] **Scheduled queries** (P6 audit rows, P7 staleness, P8 silent deployments): run read-only against
  `joobqui-control-db` from `<owner to fill>` every `<owner to fill>` minutes, notify `<owner to fill>`.
- [ ] **Stripe:** Dashboard, Developers, Webhooks, the endpoint `https://app.joobq.io/billing/stripe/webhook`: confirm
  failed-delivery emails go to `<owner to fill>`.
- [ ] **Render:** notifications for a failed deploy and an unhealthy service go to `<owner to fill>` (where the setting lives is Render's).
- [ ] **Status page** at `<owner to fill>` with the five components above, subscribers by email enabled, fed by the uptime
  monitor where the provider allows it. Then the two links under "Links" (a website change and a Terms change).
- [ ] **Decisions, written above in place of the markers:** severity scale `<!-- OWNER: decide -->`; paged people and tool
  `<!-- OWNER: decide -->`; time to acknowledge and to the first status post `<!-- OWNER: decide -->`; hours covered
  `<!-- OWNER: decide -->`.
- [ ] **Done when** (the issue's test): stop the portal on staging; a page arrives within the failure window you set, the
  status page shows the incident, and the resolved post goes out when it is started again. Record the measured times
  here: `<owner to fill>`.

## Backups and recovery for the portal

The portal database (`joobqui-control-db`: Render PostgreSQL 17, plan `basic-256mb`, 15 GB disk with autoscaling, region
`oregon`, no high availability and no read replica, as Render's API reported on 2026-11-22; `ipAllowList: []` in
`render.yaml`, so nothing outside Render's private network reaches it) holds every organization, member, deployment, licence and
billing record. Without it no server renews its licence: consoles lock as described above. Self-hosted backups are
"Backup and restore"; the generic control-plane commands are in `docs/control-plane/control-plane-operations.md`.

**Render's backups.** `[OWNER: confirm on the database's Render page whether plan basic-256mb includes automated backups
and point-in-time recovery; upgrade the plan if it does not.]` Record what Render states: backup frequency `[OWNER]`,
point-in-time window `[OWNER]`, retention `[OWNER]`, and the date checked `[OWNER]`. A Render restore makes a new database:
the service's `DATABASE_URL` must then point at it. It comes from `fromDatabase: joobqui-control-db` in `render.yaml`,
so a value set by hand in the dashboard is put back at the next Blueprint sync: change the `fromDatabase` name in
`render.yaml`, or keep the override and pause Blueprint syncs until that change is merged.

**A second copy outside Render**: `.github/workflows/portal-backup.yml`, every night at 07:17 UTC. It dumps the
database, restores the dump into an empty scratch database on the runner and runs `script/portal-restore-check` on it
(so every backup has been restored once; the run's summary shows the row counts and the newest rows), encrypts the dump
with [age](https://age-encryption.org) to a public key, and keeps the encrypted file as an artifact of the run for 90
days. The private key is not on GitHub. It does nothing until both exist:

- variable `PORTAL_BACKUP_AGE_RECIPIENT`: the public key. `age-keygen -o portal-backup-key.txt` prints it; the file is
  the only thing that reads a backup, so it goes with the keys in the table below (two places, offline).
- secret `PORTAL_DATABASE_URL`: the database's external URL from Render, with `?sslmode=require`.

The database takes no outside connections today, and GitHub's runners have no fixed address: the workflow needs an
entry in the database's access control on Render (and the same entry in `ipAllowList` in `render.yaml`, or the next
Blueprint sync removes it). That opens the database's port to the internet behind its password and TLS. If that is
not acceptable, run the same three commands from a Render cron job in `oregon` instead and upload the encrypted file
to storage in another account. Artifacts of a private repository are readable by its collaborators (encrypted here)
and are deleted after 90 days: for a longer history, copy them elsewhere.

To read a backup: download the artifact of a run, `age -d -i portal-backup-key.txt -o portal.dump portal-<time>.dump.age`,
then the restore below. By hand, the dump is:

```bash
umask 077
pg_dump --format=custom --file=portal-$(date -u +%Y%m%dT%H%MZ).dump "$DATABASE_URL"
# encrypt to a public key so the job holds nothing that decrypts it, then upload and delete the plain file
```

A failed run of the workflow is the "backup failed" signal, and `.github/workflows/portal-uptime.yml` fails once a day
when the newest successful run is older than 36 hours.

**The weekly funnel report**: `.github/workflows/funnel.yml`, every Monday at 06:23 UTC. It counts the customer
organizations that reached each stage of the marketing funnel in the week that just ended (`script/funnel.sql`: signed
up, started the trial, connected a server, ran workers, paid, and who is still paying), adds the package registries'
download counts and the repository's stars (`script/funnel.mjs`), and posts the report as a comment on the weekly review
issue (#174), with the week's ledger line as JSON. The plan it belongs to is `docs/strategy/marketing-factory-plan.md`.

- It reads the same database as the backup, so it needs the same access (the paragraph above), and does nothing until
  secret `PORTAL_DATABASE_URL` exists. Better: make a role that can only read (`CREATE ROLE funnel LOGIN PASSWORD ...;
  GRANT pg_read_all_data TO funnel;`) and put its URL in secret `FUNNEL_DATABASE_URL`, which is used first.
- Its session is opened read-only (`default_transaction_read_only`) and the query selects counts: no organization's
  name or slug and no account's address leaves the database. The counts themselves do reach GitHub.
- An organization a platform admin belongs to is never counted. Name test organizations in variable
  `FUNNEL_EXCLUDE_SLUGS` (comma-separated slugs).
- Secret `FUNNEL_GITHUB_TOKEN` (a token that may read `azutoolkit/joobq`'s traffic) adds clones and views, which GitHub
  keeps for 14 days only. Variable `FUNNEL_ISSUE` posts somewhere other than #174.
- `spec/control_plane/funnel_sql_spec.cr` runs the query against the migrated schema: a migration that renames a column
  the report reads fails that spec. A week can be reported again by hand (`week_start`, a Monday); a manual run posts
  only when `post` is ticked.

**Keys and secrets the database cannot be read without.** Keep each in two places outside Render and outside the
repository, `[OWNER: place 1]` and `[OWNER: place 2]`, and note the date each copy was last checked against Render's value
`[OWNER]`:

| Secret | On Render | Lost means |
|---|---|---|
| Identity signing key (`secrets/authly-v2/signing_key.pem`, key id `identity-v2`) | Secret File `authly_signing_key.pem` | Every licence key sold is invalid; sign-ins and servers must start over under a new key. Its public half is compiled into the self-hosted server (`src/services/licensing/trusted_keys.cr`): a new key needs a new self-hosted image, and servers reconnect at their next renewal; tokens already issued verify until they expire |
| Identity public key ring (`secrets/authly-v2/public_keys.json`) | Secret File `authly_public_keys.json` | Rebuildable from the signing key's public half, but `serve` stops without it |
| JoobQ Pro signing key (`secrets/pro_signing_key.pem`, kid `joobq-pro-prod-1`) | Secret File `pro_signing_key.pem` | No Pro key can be issued; a new key needs its public half compiled into a new self-hosted image and joobq-pro |
| `JOOBQUI_SECRETS_KEY` | Environment | Second-factor secrets in the database are unreadable (on the portal it seals only those; channel secrets are self-hosted) |
| `JOOBQUI_ENCRYPTION_KEYS` (the whole ring, old keys included) | Environment | Sealed values in the database are unreadable |

Render can make again what is not in this table: `JOOBQUI_METRICS_TOKEN` (generated), the SMTP credentials, the Stripe
keys and webhook secret (from the provider's dashboards) and `GITHUB_TOKEN`.

**Recovery point and recovery time.** Recovery point (data that may be lost): `[OWNER]`. Recovery time (from the decision
to restore to `/health/ready` answering `200` on the restored database): `[OWNER]`. Neither may be guessed:
- The recovery point is the gap between restorable points: Render's point-in-time granularity if the plan has it, else
  Render's backup interval, else the off-Render schedule. Confirm it with a real restore: `script/portal-restore-check`
  prints the newest `last_heartbeat_at`, `billing_events.created_at` and `control_audit.created_at` in a backup; compare
  them with the time the backup was taken.
- The recovery time is the restore (the script prints its seconds; Render's restore time is read from the Render
  dashboard) plus pointing `DATABASE_URL` at the new database, the deploy, `migrate` and the first `ready`. The control
  plane row of `docs/runbooks/recovery-drill.md` section 1 (#62) records dump, restore and app-up times on staging; scale
  them by database size (`SELECT pg_size_pretty(pg_database_size(current_database()))` on both).

**A restore from a real production backup, once and dated.** Make a scratch database (its name containing `scratch` or
`restore`), on a staging server or locally, never the production one, then:

```bash
PROD_DATABASE_HOST="<production host>" PROD_DATABASE_NAME="<production database name>" PGPASSWORD=… \
  script/portal-restore-check portal-<time>.dump "postgres://<user>@<host>/portal_restore_<date>"
```

The URL carries no password (the script refuses one, so it never shows in `ps`): give it in `PGPASSWORD` or
`PGPASSFILE`. Never type a production URL or password on that machine. It refuses a database name without `scratch` or
`restore` (also when `dbname=` or `service=` would override it, and again on `current_database()` once connected), a
target whose host and database name both equal `PROD_DATABASE_HOST` and `PROD_DATABASE_NAME`, and a database that is
not empty; it
restores, runs `doctor` against the copy when `joobqui-control-plane` is on the PATH (with the portal's secrets in the
environment), and prints the counts of `organizations`, `billing_accounts` and `licensed_deployments`. Then start the
portal against the copy with Stripe **test** keys only (`doctor` prints `"billing":"test"`), so maintenance cannot touch
live customers, and check `/health/ready`. The copy holds personal data, password hashes and the production secrets it
is read with: use a trusted machine, unset `SMTP_*` (the copy's addresses are real), and when done drop the scratch
database and delete the dump and the secrets, and record that you did. Record it:

| Date | Who | Backup taken at | Restore (s) | App ready (s) | Counts as expected | Copy, dump and secrets deleted |
|---|---|---|---|---|---|---|
| `[OWNER]` | | | | | | |

**After a production restore**, the self-hosted list in "Backup and restore" applies (re-check admins; revoke again what
was revoked after the backup; erase again who was erased), and for the portal also:
- Stripe is newer than the database: maintenance re-reads up to 20 subscriptions a minute whose evidence is older than
  6 hours, and webhooks that failed during the outage are sent again by Stripe. Run the staleness query above until it
  returns 0, then the billing query of `docs/runbooks/stripe-billing-test-mode.md` for a few paying organizations.
- Servers connected or reconnected after the backup are unknown or hold credentials the backup does not have: their
  check-ins answer `401`, which ends their licence and Pro key at once. Find them (deployments missing from
  `licensed_deployments`, customer reports) and ask them to reconnect.
- Portal sessions, access tokens and machine clients revoked after the backup are valid again. `sessions-revoke-all`
  ends them all, with the cost listed in `docs/runbooks/recovery-drill.md` section 4 (every machine client must be made
  again).
- Platform commands run after the backup (`platform:extra-deployments`, `platform:grant-license`, overrides) are lost with
  their `control_audit` rows: run them again from your own record of them.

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

The self-hosted verification link asks for the password chosen at sign-up (a wrong one leaves the link usable), so an account made with someone else's address cannot be activated by that person following the link. Its owner uses **Forgot password** instead: a reset link also reaches an account still waiting for confirmation, confirms the address and replaces the squatter's password (an account an administrator switched off gets none). An administrator who activates a waiting account keeps the sign-up password: reset it first if the address may have been taken.

Order matters: web refuses to start when `JOOBQUI_REQUIRE_EMAIL_VERIFICATION` is on and `SMTP_HOST`, `SMTP_USERNAME` and `JOOBQUI_PUBLIC_URL` are not all set, and `fly secrets set` redeploys, so uncomment and set `JOOBQUI_PUBLIC_URL` before (or in the same deploy as) the SMTP secrets and the verification flag. Without `JOOBQUI_PUBLIC_URL` mail counts as not ready even when SMTP is configured. Without `SMTP_FROM`, a self-hosted server sends from the SMTP user name when that is an address, else from `noreply@` the mail server's host (never a JoobQ address); `SMTP_FROM_NAME` defaults to `JoobQ`. The portal is different: its sender defaults to `support@joobq.io`.

## Worker on Fly

The `worker` group is `./joobqui --worker`: it skips the start-up checks and the migrations (web owns the schema, so on a first deploy or one with a new migration the worker can start jobs before web has migrated; deploy web first or restart the worker afterwards), it needs the same secrets as web (`DATABASE_URL` is read at load), and it has no health check, so a hung worker is not detected (Fly restarts a crashed one). Each group opens its own Redis pool (`REDIS_POOL_SIZE`, 500 in `fly.toml`), so with both running the database sees up to twice that many connections: lower it if your Upstash plan limits connections.

## Shutting down

On SIGINT or SIGTERM the web process stops accepting requests, then `JoobQUI::Shutdown` (src/initializers/shutdown.cr) runs four steps in order and logs any that fail or time out without skipping the next: the API's background work, `JoobQPro.shutdown` (workflow workers resign the scheduler lease; the metrics, alert and percentile loops stop), `JoobQ.shutdown` (JoobQ's schedulers and queues; it waits for running jobs and puts back any still running at its deadline, so jobs must be safe to run twice) and finally the leader leases (alerts, retention), so no other instance takes over while this one finishes. The two library calls share one 20 s budget (each gets what is left, at least a second). The process exits 3 when a step failed or ran out of time. The Azu server owns the signals, so JoobQUI does not use `JoobQ.forge`'s trap; a `--worker` process does use it (it traps SIGTERM, SIGINT and SIGHUP, exits 0 after a clean shutdown, 3 when jobs were abandoned at the deadline). Give the platform a stop timeout above 20 s (`fly.toml` sets `kill_timeout = '25s'`).

## Console routes with dots in run ids

A deep link or reload of `/ui/workflow-archive/run.v2` (a run id with a dot) now gets the console shell. A missing file of a type the build emits (`.js`, `.css`, `.png`, `.json`, ...) still answers 404, so a run id that ends in one of those extensions cannot be opened by deep link (open it from the list).

## Authly identity migration

This is a staged migration. Deploy this compatibility release everywhere before changing issuance. The Authly prerequisite patch is pinned to `a168ce5ae544f6682ac302e473492b008932a6fd` ([upstream PR 30](https://github.com/azutoolkit/authly/pull/30)); upstream review remains a production cutover gate. Do not remove migration history or imported password/factor records.

1. Back up PostgreSQL and the original factor encryption key. Run `joobqui migrate` on SaaS, and upgrade/migrate each private agent. A database containing legacy encrypted factors must retain its original `JOOBQUI_SECRETS_KEY`; use that value in `JOOBQUI_SECRETS_KEY_FILE`, not a newly generated value. The additive migrations copy existing ciphertext and unused recovery-code hashes without resetting factors, and map external identities by issuer and subject. Independent self-hosted databases must not be joined by numeric account ID or email.
2. Generate a distinct identity signing key with `scripts/init-authly-signing.py`. Configure `JOOBQUI_AUTH_ISSUER` as the central HTTPS origin, `JOOBQUI_AUTH_KEY_ID`, `JOOBQUI_AUTH_SIGNING_KEY_FILE`, and `JOOBQUI_AUTH_PUBLIC_KEYS_FILE` (JSON mapping key ID to PEM public key). `deploy/compose.authly.yml` provides the Compose overlay. Keep the separate license-proof signing and compiled public trust keys unchanged.
3. Set SaaS `JOOBQUI_AUTH_MODE=dual` with `JOOBQUI_AUTH_ISSUE=false` to deploy compatibility readers to every replica. After readers and keys are deployed, set `JOOBQUI_AUTH_ISSUE=true` to switch issuance. The retirement clock starts at first new issuance, not reader preparation. The default `legacy` mode is the initial preparation configuration; `dual` reads existing and Authly credentials; issuance is controlled separately. Existing sessions keep their original expiry. Agents receive the same issuer/public ring, never the SaaS private key. Upgrade agents in `dual` mode with their existing HMAC secret, then set each gateway operations-service entry's `auth_protocol` to `authly`.
4. Upgrade each paid console binary, then register its capability with `joobqui deployment-auth-protocol DEPLOYMENT_UUID authly`. Legacy deployments continue receiving opaque codes/tokens until this operator-controlled registration changes. New paid tokens use Authly code exchange, mandatory S256 PKCE and online introspection. Their expiration is capped by the browser session, parent source session and paid period. Positive introspection caches remain limited to five seconds. The signed license proof remains mandatory.
5. Replace automation with `joobqui client-create NAME 'console:read console:write' ORGANIZATION_UUID ACCOUNT_ID [ENVIRONMENT_UUID]`. Client creation, rotation and revocation are also available to human organization admins at `/v1/tenant/security/clients`. Save the one-time secret in a secret manager. Token requests use `POST /oauth/token`, `grant_type=client_credentials`, and an explicit subset of registered scopes; HTTP Basic and form authentication are supported. Access tokens last five minutes, follow the owner's current membership/role and cannot create human browser sessions. `client-rotate CLIENT_UUID [ORGANIZATION_UUID]` immediately invalidates old secrets and access credentials; `client-revoke` disables the client.
6. Provision a separate platform metrics client with `joobqui client-create prometheus metrics:read`. Put its secret in a mounted file and use `deploy/prometheus.authly.yml`. Prometheus obtains and renews the short-lived credential using its [OAuth configuration](https://prometheus.io/docs/prometheus/latest/configuration/configuration/#oauth2). Remove the static metrics token only after scrapers migrate.
7. Target a 30-day transition. `authly_migration` records the transition start and most recent accepted legacy central credential or gateway HMAC issuance. Do not retire while registered integrations still use legacy credentials. `JOOBQUI_AUTH_MODE=authly` refuses startup before 30 days, before seven days without recorded legacy central usage, while an enabled paid deployment is registered as legacy, or while an unexpired legacy automation credential remains unrevoked. Gateway configuration also refuses legacy agent protocols. Retired mode refuses credential-paste browser exchange and static metrics credentials. Remove obsolete storage only in a later, separately reviewed migration after the rollback window.

During the transition, roll back to this compatibility release with the same key ring and database migrations. Never roll back to a binary that cannot read Authly credentials. `retired_at` is durable: switching an already retired issuer back to `dual` does not silently re-enable old credentials. An explicit incident recovery procedure is required for that decision.

Signing rotation: publish the new public key to all verifiers first, keeping the old public key. Switch the central active key ID/private key. Keep active and retiring public keys for at least the longest remaining issued credential lifetime (one hour), including clock/deployment rollout margin. Agents verify only the configured issuer and public ring; token-provided key URLs are never fetched. Unknown keys fail closed. The issuer publishes `/.well-known/jwks.json` for configured consumers.

### Central account controls

Passwords remain bcrypt. `POST /auth/login` returns the existing identity or a structured `mfa_required` challenge; complete it at `/auth/login/mfa`. Challenges expire after five minutes, allow five attempts, and are single use. TOTP steps and recovery codes cannot be replayed. Set `JOOBQUI_MFA_REQUIRED_ROLES=admin,operator` to enforce enrollment across all memberships, regardless of the currently selected organization. Restricted enrollment sessions can only inspect identity, enroll and sign out. Browser credentials remain in Secure HttpOnly cookies with CSRF checks; frontend storage contains no access tokens or passwords.

Personal factor management lives at `/auth/mfa`, `/setup`, `/enable`, `/disable`, and `/recovery-codes`. It requires a human browser session. Tenant administrators cannot reset another person's global password or factor. Platform operators can reset passwords with `account-password` and reset a factor with `account-mfa-reset ACCOUNT_ID`; account changes revoke old/new sessions, licensed children and owned clients in the same database transaction. Password reset preserves the second factor.

Optional SMTP settings (`SMTP_HOST`, `SMTP_PORT`, `SMTP_USERNAME[_FILE]`, `SMTP_PASSWORD[_FILE]`, `SMTP_FROM`) enable `/auth/password/forgot`, `/auth/password/reset`, `/auth/email/resend`, and `/auth/email/verify`. Recovery links carry tokens in the URL fragment; tokens are stored only as hashes and consumed transactionally. A reset link is also mailed to an account whose email is not verified yet; following it sets the password and marks the email verified, since the link proves the inbox. A verify link asks for the password chosen at sign-up (a wrong one leaves the link usable), so someone who signed up with another person's address cannot be activated by that person following the link. Every request answers the same whether or not the address has an account, and each address gets at most 3 links per 15 minutes. Signup (`POST /auth/accounts` and the portal's `POST /auth/signup`) stays closed (`403`) unless `JOOBQUI_SIGNUP_POLICY=open` is explicitly configured with SMTP; without Authly it is always closed, and the console shows its sign-up link only when `/auth/capabilities` says `sign_up: "open"`. A newly verified account receives no organization membership automatically.

Configure external providers in an operator-managed JSON file selected by `JOOBQUI_SSO_PROVIDERS_FILE`:

```json
[
  {
    "organization_id": "REPLACE_WITH_ORGANIZATION_UUID",
    "issuer": "https://identity-provider.example",
    "client_id": "joobqui",
    "client_secret_file": "/run/secrets/oidc_client_secret",
    "name": "Organization SSO",
    "role_map": "operations=operator,*=viewer",
    "auto_provision": false
  }
]
```

Register `https://CENTRAL_ORIGIN/auth/oidc/callback` at the provider. PKCE, nonce, browser-bound state, issuer/audience, verified email, JWKS signature and outbound-network checks are shared with the existing federation validator. Provisioning and email linking require explicit opt-in. Group mapping affects only the configured organization and preserves manually locked roles and the last active administrator. Required local MFA still applies after SSO.

### Verification and operational gates

Run `CONTROL_TEST_DATABASE_URL=... crystal spec spec/identity spec/control_plane` against a disposable control database. The full suite additionally needs its own disposable `DATABASE_URL` and Redis. Run both Nuxt modes and `frontend/console-e2e/identity.spec.ts` plus existing licensing/browser suites. CI explicitly includes the database-backed identity tests.

Monitor credential-free request status logs for issuance/authentication failures, licensing failures and unavailable identity stores; inspect `authly_migration.legacy_last_used_at` during transition. Agent replay identifiers persist in `authly_request_replays` across replicas/restarts; datastore failure denies execution. Delegated JWTs bind organization, environment, caller, role, browser status, exact method/target/body digest and a maximum 30-second lifetime. WebSockets retain five-second reauthorization, and mutation requests are not automatically retried. Validate staged key rotation, secret rotation, revocation, metrics reacquisition and rollback in the deployment environment before production cutover.


## Native CQL database integration

Mappings use CQL's explicit binding APIs. `Record.on(db)` carries the database through reads and record persistence; `Record.insert(db)`, `.update(db)`, and `.delete(db)` provide callback-free statement builders and preserve supplied natural keys. Reuse a `CQL::Binding` across related models. When an operation needs nested transactions, pass the `DB::Transaction` object rather than its connection. CQL borrows these resources and does not close the caller's pool.

Self-hosted and control-plane migrations select their own module namespace through `MigratorConfig#migration_namespace`, with `auto_sync: false`. Readiness uses `CQL::Migrator.ready?`, which does not create the ledger or acquire a migration lock. Historical migration versions, names, and operation order are retained; already-applied migrations remain skipped. The native TEXT/TIMESTAMPTZ declarations replace application type overrides without an upgrade-time data conversion.

JoobQUI pins [CQL 1.1.0](https://github.com/azutoolkit/cql/releases/tag/v1.1.0), released from [CQL PR 67](https://github.com/azutoolkit/cql/pull/67). Tenant predicates, composite-key writes, advanced indexes, SQL default expressions, and application-specific atomic writes remain in JoobQUI.
