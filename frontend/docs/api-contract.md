# Console ⇄ server contract (`/api/v1`)

Same origin; session cookie or `Authorization: Bearer`. Mutations made with the cookie need `X-Requested-With: joobqui`.
Errors: `{ "error": { "code", "message", "details", "request_id" } }`; `401` means sign in. Lists:
`{ "items": [...], "next_cursor": string|null }`, `limit ≤ 200`. Every route has a least role (`viewer`, `operator`, `admin`; see
"Roles" below), and `GET /openapi.json` lists them all (`x-required-role`).

| Method & path | Purpose |
|---|---|
| `GET /capabilities` | `api_version`, `versions`, `features{…}`, `sign_up` (`"open"`, `"invite"` or `"closed"`: who may create an account), `limits` |
| `GET/POST/DELETE /session` | current session `{user, expires_at, role, mfa_enrolling}` (`expires_at` is `null`: the cookie carries it) / login `{user,password}` (answers the same shape; the console then calls `GET /session` so the role it shows is the one the server enforces) / logout. `role` is `"viewer"` (read only), `"operator"` (also changes queues, jobs, dead letters, workflows, schedules and alert rules) or `"admin"` (also manages users, tokens, notification channels and reads the audit log). `mfa_enrolling` is `true` while the account still has to set up a second factor (see `POST /session/mfa`) |
| `POST /accounts` `{email,username,password,invite?}` | create an account (`201 {user, verification_required}`: the email it signs in as, and whether the account stays inactive until the mailed link is followed; `422` when refused, with the reasons in `message`). The account is a viewer, or has the role the invite carried; it signs in afterwards through `POST /session`. Governed by `JOOBQUI_SIGNUP`: `closed` (the default) answers `403 sign_up_closed`; `invite` needs a one-use `invite` code (`403 invite_required` without a valid one; a code is kept when the sign-up it was used for is refused); `open` lets anyone in |
| `POST /password/forgot` `{email}` · `POST /password/reset` `{token,password}` | public. Forgot always answers `202 {message}` (the same for every address); reset answers `204`, or `422` when the link is stale or the password too weak |
| `POST /email/resend` `{email}` | public; mails a new confirmation link to an account that still waits for one. Always `202 {message}`, the same for every address |
| `POST /email/verify` `{token}` | public; activates an account made while `JOOBQUI_REQUIRE_EMAIL_VERIFICATION` is on (`204`, or `422` for a stale link) |
| `GET /workflows` `?status&name&search&cursor&limit` | list; `name` is exact, `search` is a case-insensitive substring of id or name |
| `POST /workflows/bulk` | operator. Terminate, cancel, signal or re-drive many runs at once; see "Bulk workflow operations" |
| `POST /workflows` `{name,input?,id?}` | start |
| `GET /workflow-definitions?q&cursor&limit` | viewer. The names `POST /workflows` accepts: every workflow this server or a worker has registered, once each whatever its versions, sorted. There can be thousands, so it is a search and a page: `q` is part of a name in any case, `limit` is 50 by default and at most 200, `cursor` comes from the previous page's `next_cursor` (an offset into the sorted list: a name registered between two pages can shift the next one by a row; `422` for one the server did not make). Answers `{items: [{name}], next_cursor, total, truncated}`: `total` counts all the matches, `truncated` says the engine holds more than the 20,000 names the server lists (narrow the search). The engine has no call that lists names, so the server scans Redis for each name's `latest` pointer (tens of ms in 200,000 keys, measured locally; the cost grows with the key space) and keeps the sorted list for 15 s (a worker that has just started may take that long to appear). The Workflows page opens on its Registered tab (the runs are the second tab; a link with a status or attribute filter, or `?tab=runs`, opens the runs): the first page in a box of fixed height with a filter and "Load more"; the Start dialog asks for 8 matches of the name being typed |
| `GET /workflows/:id` · `GET /workflows/:id/history?after_seq` | detail (with steps) · events |
| `POST /workflows/:id/signal` `{name,payload?}` · `…/query` `{name}` | signal · read-only query |
| `POST /workflows/:id/terminate` · `…/cancel` `{reason?}` | end now · cancel with compensation |
| `POST /workflows/:id/steps/:step/retry` | re-run a failed activity step |
| `POST /workflows/:id/redrive` | start a new run with the same name and input as a failed/terminated/cancelled/timed-out one; returns the new run (`409` otherwise) |
| `GET/POST /workflow-attributes` · `POST /workflows/:id/attributes` | search attributes: the registered names and types (admin registers one) · set and remove attributes of an open run (operator). `GET /workflows` takes `eq`, `range` and `prefix` filters. See "Workflow search attributes, schedules and lifecycle" |
| `GET/POST /workflow-schedules` · `GET/PUT/DELETE /workflow-schedules/:id` · `POST …/:id/pause\|resume\|trigger\|backfill` · `GET /workflow-scheduler` | recurring starts of a workflow (not the JoobQ `/schedules` above) and whether anything is firing them |
| `GET /workflows/:id/runs` · `POST /workflows/:id/replay\|migrate\|continue-as-new` · `POST/GET /workflows/:id/updates/:name\|:update_id` | continue-as-new chains, replay against the deployed definition, migration of an open run, validated updates |
| `GET /workflow-retention` | whether and how finished workflows are pruned |
| `GET /workflow-builds` · `GET /workflow-builds/pinned` · `POST /workflow-builds/:build/promote\|retire\|repin` · `POST /workflows/:id/repin` | worker build ids: the compatibility sets, what is pinned to them, promoting a build for new runs, retiring one, moving runs between builds. See "Worker build ids" |
| `POST /workflows/:id/scopes/:scope/cancel` `{reason?}` | cancel one cancellation scope of a running workflow. See "Cancellation scopes" |
| `GET /workflow-archive` · `GET /workflow-archive/:id` · `POST /workflow-archive/:id/replay` | closed runs exported before retention deleted them. See "History archive" |
| `GET /queues` · `POST /queues/:n/pause\|resume\|clear` · `PUT /queues/:n/concurrency` `{concurrency}` · `PUT /queues/:n/throttle` `{limit,period_ms}` · `DELETE /queues/:n/throttle` | queues; each item's `throttle` is `{limit, period_ms, source: "config"\|"console"}` or `null` (see "Queues and dead letters") |
| `GET /dlq` `?queue&cursor&limit` · `POST /dlq/redrive` `{jids}` · `POST /dlq/purge` `{jids}\|{queue,all:true}` | dead letters; bulk calls return `{succeeded,missing,unredrivable,conflicted}` |
| `GET /workers` | registered worker nodes |
| `GET /schedules` · `GET /schedules/:id` · `POST /schedules/:id/pause\|resume` · `POST /schedules/:id/run` | configured cron and interval schedules `{id,name,kind,expression,timezone,job_class,queue,args,paused,paused_by,next_runs,last_run,problem}`; pause and resume answer the schedule, `run` answers `202 {job_id,queue,schedule}` (`429` + `Retry-After` when limited, `422` for a schedule that cannot run). Needs `features.schedules` |
| `GET /telemetry/summary?window=1m\|15m\|1h\|24h\|7d` `&queue=` | KPIs + series; with `queue`, `latency` and `kpis.p99_ms` are that queue's (empty / null when it ran no job in the window or does not exist) while throughput and the other numbers stay system-wide; the reply lists `queues` that have run jobs since the server started (at most 20, then `(other)`) and echoes `queue`. Needs `features.latency_by_queue`. The `metrics.tick` event carries `latency` (all queues together) and `latency_by_queue` (`{queue: {p50,p95,p99}}` for each queue that ran a job in the last minute, `(other)` included once more than 20 queues are in use); a chart of one queue takes its live points from there, and a queue missing from it ran nothing lately. Older servers send no `latency_by_queue`. |
| `GET /alerts` · `GET /alerts/active` · `GET /alerts/history?limit` · `GET /alerts/options` | alert overview `{summary, active[], pending[], recent[]}` · firing/acknowledged alerts · resolved ones, newest first · the metrics, operators and severities a rule may use. Times are Unix ms. Rules are checked every 30 s by the server; there is no event for alerts, so the console polls every 15 s |
| `GET /alerts/rules` · `POST /alerts/rules` `{name,metric,operator,threshold,severity?,duration_seconds?,description?}` · `PUT /alerts/rules/:id` `{enabled}` · `DELETE /alerts/rules/:id` | rules (operator to change; `422` for an unknown metric or a `queue`, since rules apply to the whole system; `builtin` marks the library's own rules, which come back as defined after a restart) |
| `POST /alerts/:id/acknowledge` | operator; `404` unless the alert is active |
| `GET/POST /notification-channels` · `GET/PUT/DELETE /notification-channels/:id` · `POST …/:id/test` | **admin only, reads included.** Channels `{name, kind: email\|slack\|pagerduty\|webhook, enabled, min_severity, email?, url?, secret?}`. Answers carry `url_host` and `has_secret` only: the URL and key are never returned, and an update that leaves them out keeps them (`secret: null` clears the key). `url` must be https and may not resolve to a private, loopback or link-local address (`422`). `test` sends a sample alert once and answers `{ok, attempts, status, error}` (a failed send is `200 ok:false`; a channel can be tested once every 5 s, else `429`). **Webhook deliveries** are JSON `{event: fired\|resolved\|test, sent_at, alert}` with `X-JoobQUI-Delivery: <event>:<alert id>` (use it to drop repeats) and, when a secret is set, `X-JoobQUI-Timestamp` and `X-JoobQUI-Signature: sha256=<hex HMAC-SHA256 of "<timestamp>.<raw body>" keyed by the secret>`. A receiver must recompute the HMAC over the raw body, compare in constant time, and reject a timestamp more than about 5 minutes from its clock. Slack text has `& < >` escaped; PagerDuty events use the alert's rule as `dedup_key` so a resolve closes its trigger |
| `GET /stream` (WebSocket, `?since=<id>`) | envelope `{v:1,id,ts,type,data}`; types in `types/events.ts` |
| `GET /jobs?state=waiting\|delayed\|retrying\|processing` `&queue&cursor&limit` · `GET /queues/:n/jobs` | jobs as `{items,next_cursor,total,truncated}`; `waiting` needs `queue` (next to run first), `processing` takes it as a filter, `delayed`/`retrying` are one set for every queue, so `queue` with them is `400`. `retrying` is picked out while reading the delayed set from a position: its cursor is that position, a page reads at most 5 000 entries (`truncated: true` when that ended it early, the cursor carries on), and `total` is `null`. Each item has `state`, `status`, `retries`, `scheduled_at`, `error`, `size`, `truncated` and the stored `job` as JSON, shortened to its small top-level fields when over 16 KB. Values of keys that look secret (password, passwd, secret, token, api_key, apikey, authorization, cookie, credential, private_key; any case, any depth) and `key=value` pairs of those names inside error text are `"[redacted]"`, as is the password in a `scheme://user:password@host` address, here and in `/dlq`, the exports and the schedules' `args`; a value sealed by JoobQ's `encrypted_property` (text starting `jqe1:`, in a payload at any depth or inside an error text) shows as `"[encrypted]"` and is never decrypted by the API, which holds no key. A job over 16 KB (`MAX_BYTES` 16384) is returned with its top-level fields over 512 bytes replaced by `"[<n> bytes omitted]"` (`truncated: true`). Dead jobs stay at `/dlq`. |
| `GET /jobs/:jid` | the job wherever it is (searches delayed and dead jobs, then each queue's processing and waiting lists from the tail, at most 20 000 entries in all; `404` with `details.searched_all=false` when it stopped before reading everything) |
| `POST /jobs/retry` · `POST /jobs/delete` `{state,queue?,jids}` (≤ 500) · `POST /jobs/:jid/retry` · `DELETE /jobs/:jid` | operator. Retry runs delayed/retrying jobs now and re-drives dead ones; waiting and processing jobs come back as `unsupported`. Delete refuses processing jobs (`unsupported`: a worker would put them back). A queue the console does not know is `unsupported` for run-now. Bulk calls return `{succeeded,missing,unsupported,conflicted,unsearched}`; `unsearched` are jids the search gave up on at its limit (not `missing`: they may exist); the single-job forms find the job first and return the same shape |
| `GET /export/queues` · `GET /export/dlq` `?format=csv\|json&queue&limit` | file download. Dead-letter exports hold at most 10 000 entries and 10 MB of JSON, newest first, and say so with `X-Export-Truncated: true` (JSON: `truncated`). The entries are read 200 at a time and reading stops once about 10 MB were read, so a truncated answer may be one where nothing more would have followed. CSV has no payloads, and texts starting with `=` `+` `-` `@` (or tab/CR) get a leading apostrophe |
| `POST /session/mfa` `{challenge,code}` | public. The second step of a sign-in for an account with two-factor authentication: `POST /session` answered `401` with code `mfa_required` and `details {challenge, expires_in: 300}`; send that challenge with a six-digit code from the app, or a recovery code. A challenge works once and survives five wrong codes (`401 mfa_challenge_invalid` after that: enter the password again); `401 mfa_code_invalid` for a wrong or reused code; `429` + `Retry-After` when the account or client has tried too often. Answers like `POST /session`. A session of an account whose role must have a second factor (`JOOBQUI_MFA_REQUIRED_ROLES`) and has none carries `mfa_enrolling: true` in `GET /session`, and every route but `GET /session`, `DELETE /session`, `GET /mfa`, `POST /mfa/setup` and `POST /mfa/enable` answers `403 mfa_enrolment_required` |
| `GET /setup` · `POST /setup/code` `{code}` · `POST /setup/connect` `{public_url}` · `POST /setup/test` `{redis, database_url}` · `POST /setup/complete` `{public_url, redis, database_url}` | **setup mode only**: a self-hosted server with no configuration (no bootstrap file and no `DATABASE_URL`) serves only these, the console and `/joobq/health/check` (`{status: "setup_required"}`); every other `/api/v1` call answers `503 setup_required`. `GET /setup` (public) answers `{setup_required, code_verified, data_dir, data_dir_writable, data_dir_persistent, locked, license_required, connect_available, connected, connect, enrollment_error}` (`locked`: names the environment already sets; `connected` `{organization_id, organization_name, tier, origin}` once connected; `connect` and `enrollment_error` only after the code: the device-code connect in progress `{status: pending|connected|denied|expired|failed|cancelled, user_code, verification_uri, verification_uri_complete, expires_in, error}`, and why `JOOBQUI_ENROLLMENT_TOKEN` failed at start-up). `connect` (needs the code) asks the portal for a device code for `public_url` (`422 invalid_public_url`; `502` with the portal's code, such as `too_many_pending_requests`), answers the status, prints the code in the server's log and polls the portal in the background; a new call replaces a pending code. The device code itself never reaches the browser. When the admin approved the user code on the portal the licence and the installation key are saved at once (`connected`); `complete` answers `422 connect_required` until then where a licence is needed. `code` takes the one-time code printed in the server's log (`422 invalid_setup_code`, `429` after five tries a minute) and sets a 30-minute HttpOnly cookie the other two need (`401 setup_code_required`). `redis` is `{url}` or `{host, port, user?, password?, tls?}`, both with `tls_verify?`. `test` answers `{redis: {ok, message}, database: {ok, message}}` and saves nothing; `complete` tests again (`422 setup_invalid` with `details` per field: `public_url`, `redis`, `database_url`; `422 data_dir_not_writable`), saves the encrypted bootstrap file and answers `202 {restarting: true}` before the process restarts into the server. A server that is set up answers `404` to these |
| `GET/PUT /settings` · `POST /settings/test/:kind` · `POST /settings/restart` · `GET /settings/licence` · `POST /settings/licence/disconnect` `{force?}` · `GET/POST /settings/licence/reconnect` | **self-hosted only** (`features.server_settings`), **admin in a console session** (a token gets `403 session_required`, an environment admin token `403 env_token_admin`), reads included. `GET /settings` answers `{groups: [{id, label, critical}], items: [...], pending_restart: [{name, label}], unreadable: [names]}`; an item is `{name, group, label, type: string\|bool\|int\|enum\|url\|secret\|list, help, store: file\|database\|none, apply: live\|restart, editable, locked, secret, set, value, default, source: environment\|file\|database\|default, options, min, max, pending_restart, updated_at, updated_by}`. A secret's `value` is always `null` (`set` says whether it has one). Precedence: the process environment (`locked: true`, `source: "environment"`, not editable) > the bootstrap file (`file`: the connections and the public address) or the `settings` table (`database`) > the default. `pending_restart` is a saved value that differs from what this instance started with (`licence` once a reconnect or disconnect changed the saved licence); `live` settings (mail, the client address header, the SDK token, environment-token admin) apply within seconds on every web instance through the Redis key `joobqui:settings:version` and are never pending. `PUT /settings` `{values: {NAME: value\|null}}` (null: back to the default) checks every name first and saves nothing unless all pass: `422 invalid_settings` with `details.fields {NAME: "reason"}` for an unknown, read-only or environment-set name or a value outside the rules (the reasons never echo a value). Connection values are tested before they are saved (Redis `PING`, PostgreSQL `SELECT`), and written to the bootstrap file under its lock; `JOOBQUI_PUBLIC_URL` cannot change while the server is connected, and `DATABASE_URL` cannot be cleared (`422`). Answers the list. `test/redis\|postgres\|smtp` `{values?, to?}` tries the connection with unsaved values over the saved ones (`smtp` sends a test message to `to`), gives up after 5 s, and answers `{ok, message}` (a failure is `200 ok:false`; the message never holds a password or URL; another kind is `404`). `restart` answers `202 {restarting: true}`, then this instance stops gracefully (no new requests, in-flight ones finish, then the API, workflow workers, queues and leases in the shutdown order) and executes itself again; other instances keep showing `pending_restart`. `licence` answers `{connected, organization_id, organization_name, deployment_id, tier, status, eligible, origin, last_check_in, signed_check_ins, restart_pending, reconnect}` (never the key). `disconnect` disables the server on the portal and removes the licence here, as `joobqui-selfhosted disconnect --yes` does (`409 conflict` when not connected; `409` with the portal's code and `details.force_available` when the portal answers 401 or 404, then `{force: true}` removes it anyway; `502` with the portal's code otherwise). `POST …/reconnect` starts a device-code connect for the public address and answers `{status, user_code, verification_uri, verification_uri_complete, expires_in, error}` (`422 invalid_settings` without a public address, `502` with the portal's code); `GET …/reconnect` answers the same for the connect started on this instance (`404` otherwise). Once approved the licence is saved in the bootstrap file and this instance restarts itself to use it (the portal replaced the deployment's credentials, so the old ones stop working); other instances show `licence` in `pending_restart` |
| `GET /mfa` · `POST /mfa/setup` · `POST /mfa/enable` `{code}` · `POST /mfa/disable` `{code,password}` · `POST /mfa/recovery-codes` `{code}` | the signed-in account's two-factor authentication (a session, not a token: `403 mfa_needs_session`). Status `{enabled, recovery_codes, required, pending_setup}`. `setup` answers `{secret, uri}` (base32 secret and `otpauth://` address, shown once; `409` while it is on). `enable` takes a code from the app and answers `{recovery_codes: [10 codes]}`, shown once. `disable` needs the password and a code or recovery code (`403 mfa_required_for_role` where the role must have it). `recovery-codes` replaces all ten after a valid code. Wrong codes are `401 mfa_code_invalid`; too many are `429` |
| `POST /users/:id/mfa/reset` | admin. Removes the account's second factor and recovery codes and ends its sessions; answers `{reset, sessions_ended}`. Recorded as a critical action (`mfa.reset`) |
| `GET /auth/oidc/start` · `GET /auth/oidc/callback` `?code&state` | public, for browsers: `start` redirects to the identity provider (authorization-code flow with PKCE) and sets a short-lived cookie that ties the flow to the browser; the provider sends the browser to `callback`, which signs the person in and redirects to `/ui/`, or to `/ui/login?sso_error=<denied\|unverified\|unavailable\|failed>`. `GET /capabilities` carries `sso: {enabled, name, only}`: the sign-in page shows "Sign in with `name`" when enabled, and `only` means passwords work for admins only |

Types for every payload live in `types/`; the mock driver is the executable reference.

## Server semantics

**Roles.** Each route needs a least role: `viewer` < `operator` < `admin`, each including the ones before. A route that names no role
needs `viewer` for a `GET` and `operator` for anything else that changes state (`POST`, `PUT`, `DELETE`), so a new write route is
operator-only until it says otherwise. Too low a role is `403 forbidden_role`, whatever the credential. The authority is the route table in
`src/api/resources/*` (the role of each route is also `x-required-role` in `GET /openapi.json`; a spec compares the two).

- **No sign-in** (`Api::Handler::PUBLIC`): `GET /capabilities`, `GET /openapi.json`, `POST /session`, `POST /session/mfa`, `POST /accounts`, `POST /password/forgot`, `POST /password/reset`, `POST /email/verify`, `POST /email/resend`, and, when single sign-on is configured, `GET /auth/oidc/start` and `GET /auth/oidc/callback`. Every other path, existing or not, answers `401` to a stranger before any routing happens.
- **viewer**: every other `GET` (queues, jobs and their payloads with secret-looking values masked, dead letters, workers, telemetry, workflows, schedules, alerts, the exports, `/stream`), `GET /session`, `DELETE /session`, and the account's own two-factor calls (`/mfa*`, which need a session, not a token).
- **operator**: queue pause/resume/clear/concurrency/throttle; `/jobs/retry`, `/jobs/delete`, `/jobs/:jid/retry`, `DELETE /jobs/:jid`; `/dlq/redrive` and `/dlq/purge`; starting, signalling, cancelling, terminating, retrying and re-driving workflows, and `POST /workflows/bulk`; setting search attributes, continue-as-new, replay, migrate (not `force`) and updates of a workflow; workflow schedule pause/resume/trigger/backfill; `POST /workflows/:id/scopes/:scope/cancel` and `POST /workflow-archive/:id/replay`; schedule pause/resume/run; alert rules (create, enable/disable, delete) and `POST /alerts/:id/acknowledge`.
- **admin**: workflow schedule create/update/delete, `POST /workflow-attributes`, `POST /workflows/:id/migrate` with `force`, `POST /workflow-builds/:build/promote`, `…/retire` and `…/repin`, `POST /workflows/:id/repin`; `GET /audit`; `GET /users`, `PUT /users/:id`, `GET /users/:id/export`, `POST /users/:id/erase`, `POST /users/:id/mfa/reset`; `GET/POST/DELETE /tokens`; every `/notification-channels` route, reads included; every `/settings` route (self-hosted), reads included.

`/metrics` (outside `/api/v1`) needs `viewer`; see "Metrics". JoobQ's own `/joobq/*` REST endpoints are not served: everything under `/joobq` answers `404` except `GET` and `HEAD /joobq/health/check`, which is public.

**Authentication.** Three ways in, tried in this order: `Authorization: Bearer <token>` where the token's SHA-256 is in
`JOOBQUI_API_TOKENS` (compared in constant time; a `hash:role` entry gives it a role, no role means `operator`, an unknown word `viewer`); then
`Authorization: Bearer jq_…`, a token an admin created (kept as a hash in the database and looked up on every request, so revoking it
works at once; a token that does not look like one of ours never reaches the database, one the database did not know is remembered for 5 s, and a
client network that guesses 30 well-formed unknown tokens a minute (counted in memory, per process) is not looked up at all until the minute is over); then the console's signed-in session
cookie. A stored token whose owner must enrol a second factor (`JOOBQUI_MFA_REQUIRED_ROLES`) and has not is treated as no token.
A cookie (or a login) must send `X-Requested-With: joobqui` on every state-changing request (a cross-site form cannot set it);
bearer tokens are exempt. Tokens from `JOOBQUI_API_TOKENS` belong to no account: they cannot create tokens, change or erase users or
reset another account's second factor (`403 env_token_admin`), unless the token is an admin one and `JOOBQUI_ALLOW_ENV_TOKEN_ADMIN=true`.
Sign in with `POST /session` `{user, password}`, where `user` is the email of an account. `401` always means "sign in", never a redirect. After five
failed attempts for one user from one client, further attempts get `429 rate_limited` with `Retry-After` (seconds) until
the oldest failure is five minutes old. These counts (and the sign-up, recovery, two-factor and single sign-on limits below) live in Redis, so
every instance shares them; if Redis cannot be asked a throttle counts in the memory of that process until it can, and says so in the log.
Browser sessions are the app's encrypted, signed cookies: they stop working `JOOBQUI_SESSION_TTL_MINUTES` after sign-in (60 by default, 5 to 1440;
there is no idle timeout, because the live stream keeps the expiry it saw), and signing out revokes the session on the server, so a cookie someone copied
stops working too. `POST /session` answers with the name the account signs in as, the same one `GET /session` reports.
Revocations live in Redis (`joobqui:revoked:<session id>`, kept until the session would have expired anyway; and `joobqui:sessions-ended:<account id>`,
the moment all of an account's sessions ended). Ending all of an account's sessions happens when its password changes or is reset, its role changes, it is
deactivated or erased, or an admin resets its second factor; a session that signed in at or before that moment no longer holds. If Redis cannot be asked,
a request that carries a session is answered `503` and the session is left as it is (it is not signed out by an outage); a
sign-out that cannot be recorded is an error, not a success. Besides, the account's current role and `active` flag are compared with the cookie's
(cached for 30 s per process), so a demotion or a deactivation holds even if the revocation could not be written. A Redis that evicts keys under memory pressure
can forget a revocation (use a `noeviction` or `volatile-*` policy for it).

**Accounts.** `POST /accounts` `{email, username, password}` needs no sign-in, but a browser must send the `X-Requested-With`
header. The email is stored trimmed and lower-cased, and is what the account signs in with and what `201 {user}` reports. A
password needs 8 or more characters (at most 72 bytes, bcrypt's limit; a longer one is a `422`) with upper and lower case letters, a digit and a special character; a username is 3 to 30 letters,
digits or underscores. A refusal (a weak password, a taken email, a missing field) is `422 invalid_request` with the reasons in `message`.
Where sign-up is not closed, every attempt counts against the client, whatever the answer (a refusal says whether an email is taken): ten in ten minutes, then `429 rate_limited`;
the count is shared through Redis and checked and recorded in one step. A client is the address the connection comes from, so behind a reverse proxy the server must be
told which header carries the real one (`JOOBQUI_CLIENT_IP_HEADER`, e.g. `Fly-Client-IP`), or every visitor counts as one client, for sign-in attempts too.
New accounts are active, unless `JOOBQUI_REQUIRE_EMAIL_VERIFICATION` is on and the sign-up was open (see "Password reset and email confirmation"); they sign in afterwards through `POST /session`.
An account made by sign-up is a `viewer`; an invite carries the role it was made with (`invites:create --role`), `viewer` by default. Accounts with other roles are made by an admin
from the command line (`accounts:create --role`) or by single sign-on (the role comes from the provider's groups), and changed with `PUT /users/:id`.

**Errors** are `{error:{code,message,details,request_id}}` and `X-Request-Id` is echoed on every response (a caller's own id is kept only if it is 1 to 64 of `A-Za-z0-9_.-`).
`400 bad_request` (a parameter that does not apply, e.g. `queue` for `delayed` jobs) ·
`401 unauthenticated` · `401 mfa_required` (right password, second factor needed; `details.challenge`) · `401 mfa_challenge_invalid` · `401 mfa_code_invalid` ·
`403 forbidden` (`csrf` for the missing header, `origin` for a cross-origin socket) · `403 forbidden_role` (the role is too low for the route; the console disables those controls and, if one is still refused, toasts "You need the operator role for that") ·
`403 env_token_admin` · `403 mfa_enrolment_required` (the account must set up a second factor first) · `403 mfa_needs_session` (a token called `/mfa`) · `403 mfa_required_for_role` (the role must keep its second factor) ·
`403 sign_up_closed` · `403 invite_required` ·
`402 pro_required` (the call drives a JoobQ Pro feature — the workflow engine or workflow schedules — but this deployment has no valid Pro licence; Core keeps working, only the Pro-backed routes answer this; `GET /capabilities` reports `features.pro: false` so the console hides them) ·
`404 not_found` (including a step that is not in the workflow) · `405 method_not_allowed`
(`Allow` lists the methods) · `409 conflict` (a command that no longer applies: the run already finished, the step is
not failed, the run cannot be re-driven; starting an id that belongs to another workflow; the last active admin; a token name that exists) · `405 method_not_allowed` (`/stream` without a WebSocket handshake: it is a WebSocket route only; a handshake from another origin gets Azu's plain `403`, and a wrong version `426` with `Sec-WebSocket-Version`) ·
`429 rate_limited` (sign-in, sign-up, recovery, two-factor, single sign-on, run-now, channel test; always with `Retry-After`) · `503 unavailable` (too many live connections, Redis or the audit log not answering, single sign-on's provider not answering) ·
`503 sessions_not_ended` (a password was reset but the account's sessions could not be ended) · `503 secrets_key_required` (production without `JOOBQUI_SECRETS_KEY`: the second factor cannot be turned on) ·
`413 payload_too_large` (bodies are capped at `limits.max_payload_bytes`, 256 KiB) · `422 invalid_request` (the message names the field) · `422 invalid_settings` (`PUT /settings`: `details.fields` names each setting that cannot be saved) · `500 internal_error` for anything
unexpected (logged with the request id; no internals in the response). The single sign-on callback answers a refusal with a redirect to `/ui/login?sso_error=…`, not with this envelope.

**Pagination.** `cursor` is opaque; send back `next_cursor` unchanged. `limit` is clamped to `limits.max_page`.
A malformed cursor is a `422`, not an empty page.

**Workflows.** `GET /workflows/:id/history?after_seq=N&limit=M` pages by position (the console reads all pages
to fold a run's state at any point; time travel is done client-side). `search` is a case-insensitive substring of
the run id or workflow name; with `name` or `search` the server examines the newest 1,000 runs (of the chosen status); without them it pages the status index,
and a run whose history has expired is skipped without ending the list.
`GET /workflows/:id` carries `cancel_trigger`: `"cancel"` (an operator asked) or `"timeout"` (the workflow ran out of time), meaningful once `cancel_requested` is true; absent on older servers, which the console treats as `"cancel"`.

Commands (`signal`, `terminate`, `cancel`, step `retry`) answer `204`, or `409` when they no longer apply, never a silent
success. `POST /workflows` starts a definition registered with the API server by `name` (`404` if unknown) and answers `201`
with the new run (`200` with the existing run when the same `id` is sent again, so a retried request is safe); the workers that
execute it can be anywhere. `POST /workflows/:id/redrive` starts at most one new run per original, with id `<id>-redrive`: asking
again answers `200` with that run rather than starting another.

**Queues and dead letters.** Pause and concurrency are stored in Redis (`joobq:queue:<name>:paused`,
`joobq:queue:<name>:config`), so they hold for every worker process and survive restarts; workers apply a new
concurrency at their next heartbeat (≤ 10 s); `concurrency` must be a whole number from 1 up to the server's maximum (`422`
otherwise). `concurrency` is the operator's request only while some worker would still follow it (workers apply requests made after they
started); after a redeploy it shows the configured count again. A queue is listed if it is configured, has counters, or a live worker
serves it. A queue's `throttle` (at most `limit` claims per `period_ms`, cluster-wide) has a `source`: `config` comes from the
JoobQ configuration and is read-only here (`PUT` and `DELETE /queues/:n/throttle` answer `409`; change it there); `console` was set with
`PUT /queues/:n/throttle` `{limit, period_ms}` (`limit` 1 to 100000, `period_ms` 1000 to 86400000, `422` otherwise; `204`, operator;
stored in Redis under `joobqui:queue_throttles`). The SDK gateway applies a console throttle when it hands tasks to SDK workers, and a
throttled queue gives at most one task per poll; Crystal workers read only their configuration. `DELETE /queues/:n/throttle` removes it
(`204`, also when there was none). Both emit `queue.throttled` `{queue, limit, period_ms}` / `queue.unthrottled` `{queue}` on the stream. Bulk dead-letter calls are idempotent per job: a job is `succeeded` only by the call that removed it, so
two operators racing see each id succeed once and `missing` for the other.

**Schedules.** The list is the `schedulers:` section of JoobQ's YAML configuration, which the API server and the workers read alike,
so the console can show what a separate worker process runs. Each entry's `id` is derived from its job class, pattern or interval, zone and arguments
(`emailjob-3f9a1c20`): editing a schedule gives it a new id and starts it unpaused. Cron patterns are read as wall-clock time in the schedule's
`timezone`; `next_runs` (five, RFC 3339 with that zone's offset) shift a time that does not exist at a daylight-saving change forward by the gap and
fire a time that happens twice once, except that a pattern whose hour field is `*` or `*/1` (`*/30 * * * *`, `0 * * * *`) is read as elapsed time and fires at both occurrences (other hour steps such as `*/6` behave like pinned hours: once). `args` hides the values of secret-looking keys (password, passwd, pwd, secret, token, api_key, private_key, auth, bearer, cookie, credential, dsn) as `[redacted]`, and the user and password in URL values (`scheme://[redacted]@host`). `problem` also covers unknown argument names, arguments that do not fit the job, and a `queue` that is not among the configured queues (checked only where the queue configuration is loaded). Interval schedules fire on multiples of the interval since the Unix epoch. Pausing is stored in Redis and honoured by each worker's schedule
runner, which skips a paused schedule's runs (they are not made up on resume); `next_runs` are still listed while paused. `run` enqueues one job now, even for a paused
schedule, and is limited to one call per schedule per 10 s and 12 per caller per minute. `last_run` is when the runner or an operator last enqueued the schedule (`trigger`: `schedule` or `manual`).
A schedule that cannot run is still listed, with `problem` (invalid pattern, unknown zone, job class not registered) and no `next_runs`.
Schedules registered in code with `JoobQ.config.scheduler { ... }` live inside the process that registered them and are not listed.
A schedule is defined under `joobq:` in the YAML file (`config/joobq.production.yml`, loaded only when `CRYSTAL_ENV=production`):

```yaml
joobq:
  schedulers:
    - timezone: "Europe/Madrid"          # IANA zone; JoobQ's default when left out is America/New_York
      cron_jobs:
        - pattern: "0 8 * * 1-5"         # 5 fields (or 6, with leading seconds)
          job: "EmailJob"                # a class registered with JoobQUI::Schedules::JobTypes.register (src/config/joobq.cr)
          args: {queue: "email", email: "ops@example.com"}   # the job's own fields; jid, status and error cannot be set
      recurring_jobs:
        - interval: "90 seconds"
          job: "TestJob"
```

The schedules are fired by worker processes (`bin/joobqui --worker`, which also runs the queue workers and serves no HTTP): each
worker runs a fiber per schedule, and of several workers the first to claim a tick in Redis (`joobqui:schedules:tick:<id>:<unix time>`, kept 2 h) enqueues it, so adding workers never doubles a job.
A tick whose job cannot be enqueued (three retries, 0.2 s, 1 s, 3 s) is given back so another worker may take it. The API server only lists, pauses and runs on request. A web process with no worker process
alongside it lists the schedules but nothing fires them.

**Live stream** (`GET /stream`, WebSocket, same authentication; a handshake without it is `401`; with a cookie session the
`Origin` must be the console's own, otherwise `403 origin`; bearer tokens have no such restriction). Authentication is checked
when the socket opens and again with every server ping (every 25 s; `JOOBQUI_STREAM_PING_SECONDS` changes it): when the session has expired or was signed out, the
server closes the socket with code `1008`, and the console stops reconnecting and goes to sign-in. A peer silent for
three ping intervals is dropped. The number of open sockets is capped (`503` beyond it); a socket the server closes is closed for real, and a write that cannot
complete in 15 s drops the connection. A reconnect the server refuses looks like any failed connection to a browser, so after a few
failed attempts the console asks `GET /session` and goes to sign-in on a `401`. Every frame is
`{v:1,id,ts,type,data}`; `id` is the Redis stream id. Reconnect with `?since=<last id>` and the server replays
everything after it first. If the history needed was trimmed, the stream was deleted or recreated, or the client fell behind its bounded queue, it sends
`stream.gap` (`data.missed` counts dropped frames, `0` means "could not replay"): refetch what you show. `metrics.tick`
(every 5 s) carries KPIs and is not stored.

**Trimmed events.** A `history.appended` event whose JSON is over 8 KB is announced without its big payload
values: any top-level value over 1 KB (typically a step's `input` or `output`, a signal `payload`) becomes
`{"$truncated": <bytes>}`, long text is cut, the values of an `error` object are treated alike, and `data.truncated` lists what was left out. Types, ids, kinds and flags are untouched. The stored history
is not trimmed: `GET /workflows/:id/history?after_seq=<seq-1>&limit=1` returns the whole event, which is what the
console does as soon as it receives a trimmed one (it shows a "trimmed" badge until then, and keeps the placeholder
if the fetch fails; reopening the workflow reads everything). The client may send `ping` (answered `pong`) to keep proxies from closing an idle socket.

**Telemetry.** Throughput and queue depth come from counters sampled every 5 s in memory (so they restart with
the process and a fresh server shows a short history). Latency percentiles are the run time of each job's
`perform` (failures included; queue wait, throttling and retry bookkeeping are not), of all queues together or of one queue (`?queue=`), in
milliseconds. Workers add each run to a histogram in Redis (`joobq:stats:latency`, logarithmic buckets, 8 per decade,
1 ms to about 12 min); every 5 s the server subtracts the previous reading, and long windows merge those
histograms before taking percentiles. A percentile is the middle of its bucket, so between 1 ms and about 12 minutes
it is within about 15 % of the true value (faster jobs report as 1 ms, slower ones as the last bound). An interval or window in which no job ran has no point (a gap, not a zero), and `kpis.p99_ms` is `null`
when no job ran in the last minute. Workers that predate the histogram contribute nothing.
`features.latency_percentiles` is `false` only on servers built without it; the console then hides the chart.

**Capabilities** gate the UI: a missing feature shows an empty state naming what it needs, never a broken page.

**Admin routes** (role `admin`; anyone else gets `403 forbidden_role`).
`GET /audit?actor=&action=&outcome=success|failure|denied|pending&from=&to=&cursor=&limit=` lists audit events newest first
(`{id, at, actor, role, client, action, target, detail, outcome, request_id}`; `actor` and `action` match a substring, case-insensitively; `from`/`to` are unix ms, RFC 3339 or `YYYY-MM-DD`, a date `to` covering that day;
pages are offset-based, so very deep pages get slower).
`format=csv|json` answers the whole selection (at most 10,000 events) as a file download instead of a page; an export is itself recorded (`audit.export`). CSV cells that start with `=` `+` `-` `@` (or tab/CR) get a leading apostrophe.
`GET /users` lists accounts; `PUT /users/:id` with `{role}` or `{active}` (one per call) changes one and ends that account's sessions; demoting or deactivating an account also revokes the API tokens it made (and, through their chain, the ones those made);
the last active admin cannot be demoted, deactivated or erased (`409 conflict`; checked under a database lock, so two admins cannot demote each other at once).
`GET /users/:id/export` (admin) answers `{account: {id, email, username, role, active, created_at, updated_at, oidc_issuer, oidc_subject, mfa_enabled}, audit_events: [...], audit_events_truncated, exported_at}`: the account without its password hash or second-factor secret and up to 5000 audit events naming it (audited as `user.export`; `404` for an unknown id). `POST /users/:id/erase` (admin, no body) answers `{id, tombstone, revoked_tokens, audit_rows, sessions_ended}` after deactivating the account, ending its sessions, revoking its tokens, removing its single sign-on link and second factor, and replacing its email and username with `erased-<id>@invalid`; it cannot be undone. `409 conflict` for the last active admin, an account already erased, or your own account; `404` for an unknown id.
`GET /tokens`, `POST /tokens {name, role, expires_in_days?}` (answers `201 {token, secret}`: `secret` appears only in this answer, as `jq_` + 64 hex digits; the name is 1 to 64 letters, digits, spaces, dots, `@`, `_` or hyphens, unique without regard to case, and may not be 8 hex digits; `expires_in_days` 1 to 3650, none means no expiry), `DELETE /tokens/:id` revokes (`200` with the token, `status: "revoked"`). A token is `active`, `expired` or `revoked`; `last_used_at` is updated at most once a minute.
Tokens an admin creates carry the owner account, and tokens made with those too.

**The audit log.** Every state-changing call, sign-in (including failures), sign-out and sign-up is recorded; reads are not (except the exports, `user.export` and the single sign-on callback), and bodies, passwords, tokens, codes and URLs never are.
An event is `METHOD /path` unless the route names itself; the named ones are `session.sign_in|sign_out|mfa`, `account.sign_up|create|role|erase|sso_link`, `user.role|activate|deactivate|erase|export`, `token.create|revoke|refused`,
`channel.create|update|delete|test`, `alert.rule.create|enable|disable|delete`, `alert.acknowledge`, `mfa.setup|enable|disable|recovery_codes|reset`, `password.forgot|reset`, `email.resend|verify`, `sso.start|sign_in`,
`workflow.bulk_<action>`, `workflow.attribute_register|attributes|continue_as_new|replay|migrate|update|retention`, `workflow_schedule.create|update|delete|pause|resume|trigger|backfill`, `jobs.retry|delete`, `dlq.redrive|purge`, `queue.clear|throttle|unthrottle`, `invite.create` (command line), `settings.update|test|restart`, `licence.disconnect|reconnect`, `audit.export`, `audit.purge`, `dlq.retention`, `audit.rate_limited`. Queue pause, resume and concurrency, workflow and schedule changes are `POST /queues/default/pause` and the like. Job, dead-letter and queue-clear actions name themselves, with the number of jids and how many were done in the detail.
`actor` is the account's email (or the name tried at sign-in, prefixed `attempt:` until the password is proved), `token:<name>` for a stored token, `token:` + the first 8 characters of the hash for an environment token, `sso:<email>`, `cli:<operating system user>` for a command-line task,
`system` or `anonymous`. `outcome` is `success`, `failure`, `denied` (403, or a policy refusal) or `pending`. **Critical** actions (creating or revoking a token, changing a role, activating, deactivating or erasing an account, a second factor turned off or reset,
changing or deleting a channel, a settings change that touches the Connections, Access, Sign-in & SSO or Security group, disconnecting or reconnecting the licence, the command-line `accounts:role`, `accounts:erase` and `accounts:mfa:reset`) first write a `pending` row and are refused with `503 unavailable` (the task refuses too) if it cannot be written, so a change is never made unrecorded; the action's own row follows.
A call from nobody that does not succeed (failed sign-ins, sign-ups) is recorded at most 20 a minute per client network, then one `audit.rate_limited` row; throttled (`429`) attempts and a sign-up against a closed policy are not recorded.
Events older than `JOOBQUI_AUDIT_RETENTION_DAYS` (365) are deleted at start and then daily, by the instance holding the `retention` lease (itself recorded as `audit.purge`).

**Password reset and email confirmation.** (Mail goes out only when `SMTP_HOST` is set to something other than `smtp.example.com`, `SMTP_USERNAME` is not empty and `JOOBQUI_PUBLIC_URL` is set; otherwise a request is accepted and the log says nothing was sent. STARTTLS is the only transport.) `POST /password/forgot` and `POST /email/resend` answer `202` with the same words and
headers for every address, and send the mail (or not) after answering, so neither the reply nor its timing says whether an account
exists. Each client gets ten requests in ten minutes across `/password/forgot`, `/password/reset`, `/email/verify` and
`/email/resend` (`429` with `Retry-After`, the same for everyone), and each address three reset mails and three confirmation mails an
hour; beyond that the answer is still `202` and nothing is sent. The trade-off: anyone who knows an address can use up its quota, so the
owner's own request within that hour may send nothing (a link already mailed stays good for 30 minutes; every request is in the audit
log). Reset and confirmation tokens are 256 random bits, kept in Redis only as a hash, single-use (claimed atomically) and bound to the
account (a reset token dies when the password changes); a reset link expires after 30 minutes, a confirmation link after 24 hours. Links carry the
token in the URL fragment (`/ui/reset#token=…`). `POST /password/reset` checks the password rules before it uses the token up. If the
password was changed but Redis could not end the account's sessions (after one retry) the answer is `503 sessions_not_ended`: ask for a
new reset. Redis 6.2 or newer is needed, as for JoobQ (the sign-in/sign-up/recovery throttles are one Lua script that reads the clock with `TIME` and
writes). With `JOOBQUI_REQUIRE_EMAIL_VERIFICATION=true`, open sign-up (not an invite) creates an inactive account; a fresh sign-up with the
email of an account that never confirmed and whose link has expired replaces it (never a confirmed or switched-off account).

**Bulk workflow operations.** `POST /workflows/bulk` (operator) with `{action: terminate|cancel|signal|redrive, ...}` acts on many runs:
name them with `ids` (at most 200), or select with `all_matching: true`, a required `limit` (1 to 500) and at least one of
`status`, `name`, `search` (the list's filters). `dry_run: true` returns the selected `ids` and `matched` count and changes nothing.
`reason` (terminate, cancel) and `signal` + `payload` (signal) are the single-run fields. The answer is
`{action, dry_run, matched, truncated, ids, succeeded, missing, conflicted: [{id, reason}], failed: [{id, reason}], unattempted}`:
`conflicted` is a finished run (or one not re-drivable, or already re-driven), `failed` an unexpected error, `unattempted` what the
20-second budget left unstarted. The whole call is one audit event (`workflow.bulk_<action>`) holding the filter and the counts.

**OpenAPI and a typed client.** `GET /api/v1/openapi.json` (public) is the OpenAPI 3.1 description, generated from the server's
route table (`Router#entries`), so it always matches it: `x-required-role` on each operation says the role needed (`none` for the public routes), and each route's `summary`, `tag`, `body`, `returns`, `status`, `query` and `errors`
are what its resource passed to `router.get|post|put|delete` (`src/api/openapi.cr`; schemas of `Views` records are derived from their fields). A spec fails when a registered route has no summary or the document and the router disagree. To get TypeScript types without
adding a dependency to the project, run a generator on demand:
`npx openapi-typescript http://localhost:8080/api/v1/openapi.json -o types/api.generated.d.ts` (or `curl` the file first). Use the
result with `fetch` or any client; the console's hand-written `contract.ts` stays the source of the UI's own types.

**Account management needs a session.** Creating or revoking an API token, changing or erasing a user, resetting a user's second
factor, and creating, changing or deleting a notification channel answer `403 session_required` to a stored API token, even an
admin's: only a signed-in console session (which went through sign-in and, where required, the second factor) may do them. Reads
are unchanged. An admin environment token is still allowed when `JOOBQUI_ALLOW_ENV_TOKEN_ADMIN=true`, and where
`JOOBQUI_MFA_REQUIRED_ROLES` names a role it may not mint a token with that role (`403 mfa_owner_required`).
A password reset, a reset of a second factor (admin or command line) and the linking of an account to single sign-on all end the
account's sessions and revoke the API tokens it made.

**Single sign-on roles.** If the ID token has no groups claim the account's role is never changed (a new account then gets the `*`
role, or is refused when there is none). A role changed by an admin with `PUT /users/:id` is locked (`accounts.role_locked`) and the
provider's groups no longer change it. Linking an existing account by email (`JOOBQUI_OIDC_LINK_BY_EMAIL`) needs that account's own
address to be confirmed, and replaces its password, removes its second factor and recovery codes, and revokes its tokens.

**Redaction.** Events on `/stream` (including `?since=` replays), the result of `POST /workflows/:id/query` and job lookups pass
through the same masking of secret-looking keys (one shared list, `JobPayload::SECRET_KEYS`, matched as a substring after lower-casing: an argument named `author` is masked because it contains `auth`) and of secrets in error texts. `/joobq/*` answers 404 except the public health
check. `GET /jobs/:jid` is limited to 60 lookups a minute per client (`429`).

**Two-factor authentication.** TOTP (RFC 6238: HMAC-SHA-1, six digits, 30 s steps, one step early or late accepted) with ten single-use recovery codes
(80 bits each, kept as hashes). A code is used once: the newest accepted step is recorded, so replaying it fails. Guessing is limited three ways: a sign-in challenge takes 5 tries, an account 10 tries in 15 minutes
(whichever route the guesses come by), a client network 30 in 5 minutes (`429` + `Retry-After`); turning it off also asks the password, 5 tries in 5 minutes. The secret is sealed (AES-256-GCM, bound to the account)
with `JOOBQUI_SECRETS_KEY`; in production `POST /mfa/setup` answers `503 secrets_key_required` until that key is set, and a key that changed since enrolment makes `503 unavailable` ("ask an admin to reset it").
`JOOBQUI_MFA_REQUIRED_ROLES` (e.g. `admin`) makes those roles enrol: their session after sign-in is limited to the routes in `Handler::ENROLMENT` (`mfa_enrolling: true`) until `POST /mfa/enable` succeeds, and a role that must have the factor cannot turn it off
(an admin's `POST /users/:id/mfa/reset` is the way out: the account enrols again at its next sign-in). Stored API tokens of an account that owes its factor do not work until it has one; tokens from `JOOBQUI_API_TOKENS` belong to no account, so the factor cannot reach them (a start-up warning says so).
Single sign-on skips the local second step; a role that must have a local factor is still limited to enrolling, unless `JOOBQUI_MFA_SSO_EXEMPT=true` says the provider's own factor is enough. The console draws the QR code in the browser (the secret is not sent to anyone else).

**Single sign-on (OpenID Connect).** Set `JOOBQUI_OIDC_ISSUER` (and the client id and secret, and `JOOBQUI_PUBLIC_URL`) to turn it on; `GET /capabilities` then carries `sso.enabled`. Register `JOOBQUI_PUBLIC_URL` + `/api/v1/auth/oidc/callback` as the redirect URI.
The flow is authorization code with PKCE (S256) and a nonce: `start` keeps the state, nonce and verifier in Redis for 10 minutes (usable once) and binds them to the browser with a `joobqui.oidc` cookie (`HttpOnly`, `SameSite=Lax`, path `/api/v1/auth/oidc`);
the token endpoint is called with Basic client authentication (the secret goes in the body only when the provider offers no Basic). The ID token must be signed RS256 or ES256 (keys from the provider's JWKS, kept an hour, an old copy stands in for up to a day), and its issuer, audience, expiry, nonce, `at_hash` and a true `email_verified` are checked (a minute of clock skew is allowed).
The provider's addresses are fetched like webhooks (https only, internal addresses refused, no redirects) unless `JOOBQUI_OIDC_ALLOW_PRIVATE_HOSTS=true`. The person's role comes from `JOOBQUI_OIDC_ROLE_MAP` (`group=role,…,*=role`; the highest of their groups' roles, `*` for the rest, no match and no `*` is refused) and is re-read at every
sign-in: a different role changes the account's role and ends its sessions (the last active admin cannot be demoted this way). A subject seen for the first time is matched to an existing account by email only with `JOOBQUI_OIDC_LINK_BY_EMAIL=true` (anyone who controls that address at the provider then takes over the account, so leave it off unless the
provider verifies addresses and you trust it), else gets a new account when `JOOBQUI_OIDC_AUTO_CREATE` is on (the default), else is refused. `JOOBQUI_OIDC_ALLOWED_DOMAINS` limits email domains. With `JOOBQUI_OIDC_ONLY=true` passwords work for admins only (`GET /capabilities` `sso.only`).
Start is limited to 60 and the callback to 120 a client network every 10 minutes.

**Metrics.** `GET /metrics` (and `HEAD`), outside `/api/v1`, is Prometheus text format 0.0.4. It needs a bearer token or a session with at least the `viewer` role; anyone else gets a bare `401` (`WWW-Authenticate: Bearer realm="joobqui"`), a session still enrolling a second factor `403`, other methods `405`, a failure `503`.
Scrape it with a viewer token (a stored one from the Access page, or a `JOOBQUI_API_TOKENS` entry `HASH:viewer`):

```yaml
scrape_configs:
  - job_name: joobqui
    metrics_path: /metrics
    scheme: https
    authorization: { type: Bearer, credentials: jq_… }     # or credentials_file
    static_configs: [{ targets: ["queues.example.com"] }]
```

Series: `joobqui_queue_size|processing|dead|paused|concurrency{queue}`, `joobqui_jobs_processed_total{queue}` (counter), `joobqui_job_duration_seconds{queue}` (histogram, JoobQ's buckets, no `_sum`),
`joobqui_workers_registered`, `joobqui_leader{role}` (1 on the instance holding the `alerts` or `retention` lease), `joobqui_workflows{status}`, `joobqui_workflow_pruned_total`, `joobqui_api_requests_total{method,route,status_class}` and
`joobqui_api_request_duration_seconds{…}` (the live stream and `/metrics` itself are not counted; `route` is the pattern, `unmatched` for calls refused before routing), `joobqui_metrics_truncated`, `joobqui_build_info`, `joobqui_process_start_time_seconds`.
Everything is bounded: at most 200 queues are listed per scrape (sorted by name; `joobqui_metrics_truncated` is 1 and a warning is logged when more exist), the registered workers are read once per scrape, and no job is read.
The request counters live in the memory of each instance and restart with it (use `rate()`); scrape every instance.

**Retention and governance.** Audit events: `JOOBQUI_AUDIT_RETENTION_DAYS` (365). Dead letters: `JOOBQUI_DLQ_RETENTION_DAYS` (kept for ever by default), removed oldest first in batches of `JOOBQUI_RETENTION_BATCH` (500), at most 20 batches per pass, one pass every `JOOBQUI_RETENTION_INTERVAL_MINUTES` (60) in every instance, each pass under a short lease
(`joobqui:retention:lease` in Redis, given back when the pass ends) so passes never overlap (the later one finds nothing left); each pass that removed something records `dlq.retention`. Finished workflow history is pruned only with `JOOBQUI_WORKFLOW_RETENTION_DAYS` (see "Retention of finished workflows" at the end). Personal data of an account: `GET /users/:id/export` and `POST /users/:id/erase` above.
`JOOBQUI_PAYLOAD_KEYS` (or `JOOBQUI_PAYLOAD_KEY`) holds the keys of the fields a job class declares with `encrypted_property`: they are unreadable in Redis, backups, dead letters and exports and show as `"[encrypted]"` in every view that renders a payload (jobs, `/dlq`, the JSON export, workflow input/output/history, `/stream` events); it protects those fields at rest only, not jobs in general, not while a job runs, nor your logs. A job a worker could not open is dead-lettered as itself, and its `error` is the library's message (`Job payload could not be decrypted: Class.field was sealed with key "id", which is not configured`), shown as it is; `redrivable` stays true so it can be retried once the key is back.

**Several instances.** Behind a load balancer every instance serves the same API. Shared through Redis: sign-in, sign-up, recovery, two-factor and single sign-on throttles, session revocations, invites, reset and confirmation tokens, schedule state, alert rules (written to Redis, re-read every 10 s),
and two leases (`joobqui:lease:alerts`, `joobqui:lease:retention`, 30 s, renewed by a fiber every 10 s; an orderly shutdown (SIGINT or SIGTERM) gives them back so another instance takes over at once, a crash or kill leaves them to expire within 30 s): only the `alerts` holder sends alert notifications (`JOOBQUI_ALERT_NOTIFICATIONS=off` stops an instance from sending at all), only the `retention` holder purges the audit log.
Per instance: the telemetry history (5 s samples in memory), the request counters of `/metrics`, the state of alerts (what is firing and who acknowledged it: an acknowledgement sent to another instance answers `404`), the 30 s caches of an account's standing and its second-factor duty (a reset from the command line, which is another process, reaches a running server only when its cache entry expires: up to 30 s), and the stored-token guess throttle.
A leader that loses Redis stops acting as leader no later than its lease can have passed to someone else.

## Workflow search attributes, schedules and lifecycle

These need the joobq-pro workflow engine with search attributes, schedules, versioning, continue-as-new, updates and replay. Each part has
its own flag in `GET /capabilities` `features`: `search_attributes`, `workflow_schedules`, `workflow_versioning` (migrate), `continue_as_new`,
`workflow_updates`, `workflow_replay`, and `workflow_retention` (true only while `JOOBQUI_WORKFLOW_RETENTION_DAYS` is set on the server
that answers). They also need a valid **JoobQ Pro licence**: `GET /capabilities` `features.pro` is `true` only then, and when it is `false`
every Pro flag above is `false` too and the Pro-backed routes answer `402 pro_required` (Core — queues, jobs, dead letters, workers,
schedules of plain jobs — keeps working). A licensed deployment gets its paid Pro key with the licence check-in; the organization's 14-day trial key can be set in `JOOBQ_PRO_LICENSE`. A key issued to another organization or deployment is ignored. The other flags are decided when the server is built, from whether the library it was built with has the feature: they say what *this* server can do, not what every worker in a rolling deploy runs, so an older worker may still lack a feature a newer server offers. A page whose flag is `false` shows an explanation. Times are Unix ms. Roles are in each heading; `403 forbidden_role` otherwise.
Library errors become: a bad value, name, type, cron or limit `422 invalid`; an unknown run, schedule or update `404 not_found`; a run that
has already finished, a name or id taken, or a type that does not match the registered one `409 conflict`.

### Changes to workflow shapes

`status` of a workflow (`WorkflowSummary.status`, the `workflow.updated` event, `?status=`, bulk filters) gains `"continued_as_new"`: the run
closed by moving on to a fresh run (see "Runs"); it is finished, never active, and its `closed_at` is set. `WorkflowSummary` and
`WorkflowDetail` gain these fields (always present; null or empty when not applicable):

| Field | Type | Meaning |
|---|---|---|
| `attributes` | `{ [name]: string \| number \| boolean }` | the run's search attributes as stored (a `time` attribute is epoch ms). Values of names that look secret (password, token, secret, ...) are `"[redacted]"` |
| `run` | number | position in the continue-as-new chain, 1 for a run that never continued |
| `root_id` | string | id of the chain's first run (the run's own id for run 1) |
| `continued_from` | string \| null | the previous run's id |
| `continued_to` | string \| null | the next run's id once this run has continued as new |
| `schedule` | `{ schedule_id, scheduled_at, trigger } \| null` | set on runs a workflow schedule started; `trigger` is `schedule`, `buffered`, `manual` or `backfill`; `scheduled_at` is the nominal fire time |

`WorkflowDetail` also gains `updates: WorkflowUpdate[]` (oldest first, the run's own updates) and `versions: { [change_id]: number }` (the
version each declared change was fixed at for this run). A `WorkflowUpdate` is
`{ id, name, status: "accepted"|"rejected"|"completed"|"failed", input, result, error: {type,message,retryable}|null, reason: string|null, message: string|null, accepted_at: number|null, closed_at: number|null }`
(`accepted` means still running; `reason` and `message` belong to `rejected`; `input` and `result` are masked like any payload).

History events (`GET /workflows/:id/history`, `history.appended`) have these new `type` values and `data`; every payload goes through the usual
masking, which matches keys, and the keys here are the attribute names, so the value of an attribute called `api_token` shows as `"[redacted]"`:

| `type` | `data` |
|---|---|
| `search_attributes_upserted` | `{ set: {name: value}, remove: [name] }` |
| `version_marked` | `{ change_id, version }` |
| `definition_changed` | `{ def_hash, previous }` (a migration) |
| `workflow_continued_as_new` | `{ new_run_id, name, input, signals: [{name,payload}], run, root_id, updates }` |
| `update_accepted` | `{ update_id, name, input }` |
| `update_rejected` | `{ update_id, name, input, reason, message }` |
| `update_completed` | `{ update_id, name, status: "completed"\|"failed", result?, error? }` |

`workflow_started` data may now carry `search_attributes` and `schedule`. `step_skipped` may carry `reason: "version"`.

### Search attributes

**`GET /workflow-attributes`** (viewer) answers
`{ items: [{ name, type: "keyword"|"int"|"float"|"bool"|"time", system: boolean, masked: boolean }], limits: { max_per_workflow: 20, max_registered: 100, max_keyword_bytes: 256, max_conditions: 8, max_scan: 5000 } }`
sorted by name. `system` attributes (`schedule_id` keyword, `scheduled_at` time) are set by the engine only and cannot be written. `masked`
means the name looks secret: its values are hidden in every answer and it cannot be used in a filter (`422`).

**`POST /workflow-attributes`** `{name, type}` (admin; audit `workflow.attribute_register`) registers a name for every process. The type is
final and there is no removal. `201` with the item; `200` when the same name and type exist; `409` when the name exists with another type;
`422` for a bad name (`[a-z][a-z0-9_]{0,47}`), a reserved name or more than 100 names. The server also registers the names of
`JOOBQUI_WORKFLOW_ATTRIBUTES` (`name:type,name:type`) at start.

**Start with attributes.** `POST /workflows` takes `search_attributes: { name: value }` (every name registered, each value of its type: keyword
text up to 256 bytes, int within +-2^53, float, bool, time as epoch ms or an RFC 3339 string; at most 20 per run). `422` otherwise.

**`POST /workflows/:id/attributes`** `{ set?: {name: value}, remove?: [name] }` (operator; audit `workflow.attributes`, the detail lists names, never values)
changes an open run, as one `search_attributes_upserted` event; a run that continued as new is followed to its open run. Answers
`{ id, attributes }` where `id` is the run that changed (it differs from the path id after a continue-as-new) and `attributes` its attributes now. `409` when the run has finished, `422` for an unregistered name, a value
of the wrong type, a system name or more than 20 attributes, `404` for an unknown run.

**`GET /workflows`** with at least one of `eq`, `range`, `prefix` searches by attribute (all conditions must hold; at most 8 in all). Repeat the
parameter for several: `eq=customer:acme`, `prefix=customer:ac`, `range=total:100..200` (either end may be left out, `range=due:2026-12-01T00:00:00Z..`;
the name ends at the first `:`, the range splits at the first `..`). Values are read by the attribute's type. `status`, `name` (alias `workflow`), `cursor` and `limit`
work as before; `search` cannot be combined with attribute filters (`422`). `eq` works for every type, `range` for int, float and time,
`prefix` for keyword. Results are newest first and the answer is `{ items: WorkflowSummary[], next_cursor, matched: number, truncated: boolean }`:
`matched` counts the runs found among the at most 5000 candidates the engine looks at, `truncated: true` says there may be more (narrow the filter;
put the most selective condition first). A name that is not registered, a condition that does not suit the type, a value that does not fit, or a masked name is `422`; `429` with `Retry-After` beyond 120 searches a minute per client (the engine reads up to 5000 candidates each). Without those parameters the list is unchanged
(no `matched`). Runs of one schedule: `eq=schedule_id:<id>`.

### Runs of a workflow (continue-as-new)

A run that continues as new closes as `continued_as_new` and a fresh run of the same workflow starts (ids `<root>--r<n>`). The chain is one
logical workflow: signals, `result` and attribute upserts follow it to the open run.

- **`GET /workflows/:id/runs`** (viewer; `429` with `Retry-After` beyond 60 calls a minute per client): `{ items: [{ id, run, status, started_at, closed_at, current: boolean }], truncated: boolean }`, oldest first, for the chain `id` belongs to; at most the newest 200 runs (`truncated`). `current` marks the open run (or the last one). `404` unknown run.
- **`POST /workflows/:id/continue-as-new`** `{ input? }` (operator; audit `workflow.continue_as_new`, no input in the row): closes the open run now and starts the next with `input` (default: the run's current input). `201` with the new run's `WorkflowSummary`. `409` when it cannot be done: the run is finished, is a child, or has activities running (wait or cancel).
- `terminate`, `cancel`, `redrive` and bulk operations act on one run: `terminate`, `cancel` and bulk terminate/cancel given any run of a chain act on the chain's open run, and answer `409` only when the whole chain has finished; re-drive of a `continued_as_new` run is refused (`409`). A bulk call counts it as `conflicted`.

### Replay and migration

- **`POST /workflows/:id/replay`** (operator; changes nothing; audit `workflow.replay`) replays the recorded history against the definition registered now and answers
  `{ ok, events, status, divergence: null | { index, seq, kind, reason, recorded: HistoryEvent|null, expected: HistoryEvent|null } }` where `kind` is `mismatch`, `unexpected`, `unknown_step`,
  `unsupported_version`, `definition_mismatch` or `invalid_event`. `ok: false` is `200`, not an error. Events in `recorded` and `expected` keep their type, step, attempt, time and position but carry no data (`data: null`; payloads may hold secrets), and `reason` is built by the server for a mismatch or an unexpected event (`history has <type>(<step>#<attempt>) but the code decides <type>(<step>#<attempt>)[, with other content]` or `... decides nothing at this point`), never copied from the engine, whose own wording quotes event data and can cut a secret in two. `422` with code `history_too_large` when the history is over 20000 events or about 8 MB (Redis's estimate; the engine refuses it before loading it); `404` when the run or its definition is unknown; `429` with `Retry-After` while 2 replays or migrations are already running (they are heavy: one reads the whole history).
- **`POST /workflows/:id/migrate`** `{ force?: boolean, dry_run?: boolean }` (operator; `force` needs admin, `403 forbidden_role` otherwise; audit `workflow.migrate`, the detail says migrated or not):
  moves an open run onto the latest registered definition of its workflow, after a clean replay. Answers `{ migrated, from, to, replay: <replay result> }` (`from` and `to` are definition hashes).
  `migrated: false` with `replay.ok: false` means the new code would have decided differently, so nothing changed. `dry_run: true` only replays (`migrated` is always false, `from` is the run's hash, `to` the latest hash). A finished run, or one already on the latest definition, is `migrated: false` with `replay.ok: true`.
  `force: true` migrates in spite of a divergence (admin; the run may then fail). `404` unknown run or a workflow that is not registered. The engine replays outside its write and moves the run only if the history has not grown since; after a few attempts a run that keeps changing answers `409` (try again). The same `422` and `429` as replay.

### Updates

An update is a validated request into a running workflow that returns an answer. Which updates a workflow takes is part of its definition.

- **`POST /workflows/:id/updates/:name`** `{ input?, update_id?, timeout_ms? }` (operator; audit `workflow.update`, target `<id> <name>`, detail has the `update_id` and the outcome status, never the input). `update_id` (1-64 letters,
  digits, `_`, `-`; default random, returned) makes the call idempotent across retries and runs of a chain: the first outcome is returned and the update never runs twice. `timeout_ms` is how long to wait for the answer, 100 to 30000 (default 10000).
  Answers the outcome `{ update_id, name, status: "completed"|"rejected"|"failed"|"accepted", result, error: {type,message,retryable}|null, reason: string|null, message: string|null }`:
  `200` with `completed` (the `result`), `rejected` (validation said no: `reason` is `validation_failed`, `unknown_update`, `workflow_closed`, `workflow_unwinding` or `unknown_validator` (the definition names a Crystal validator this server did not register), `message` is the handler's text) or `failed`
  (its activity failed, or the run ended first: `error.type` such as `workflow_closed`). A rejection is an outcome, not an error. `202` with `status: "accepted"` when no answer came within the timeout: the update is recorded and keeps running; ask again with
  the same `update_id` or read `GET …/updates/:update_id`. If no process runs the workflow engine the update stays `accepted`. `404` for an unknown run, `422` for a bad name or id. `result` and `error` are masked.
- **`GET /workflows/:id/updates/:update_id`** (viewer): the same outcome object for a known update (in this run or carried from an earlier run of the chain, the last 100); `404` for an unknown one.

### Workflow schedules

Recurring starts of a workflow. They are not the JoobQ schedules of `/schedules` (cron or interval jobs on a queue): different routes, different
engine. A schedule starts a run with the id `sched-<schedule>-<fire time ms>` (once per fire time, whatever the number of processes); the run has
`schedule`, `schedule_id` and `scheduled_at` set. **A schedule fires only while some process runs the joobq-pro workflow `Worker`
with its scheduler on, or the API server itself with `JOOBQUI_WORKFLOW_SCHEDULER=true`.** Creating schedules without such a process
is allowed and they just wait; `GET /workflow-scheduler` says whether one is alive.

`WorkflowSchedule`:
`{ id, workflow, status: "active"|"paused"|"completed", cron: string|null, interval_ms: number|null, timezone, overlap: "skip"|"buffer_one"|"allow_all"|"cancel_previous", catchup_window_ms, jitter_ms, max_runs: number|null, start_at: number|null, end_at: number|null, paused, input, search_attributes: {name: value}, note: string|null, created_at, updated_at,`
`next_run: number|null (null while paused or completed), upcoming: number[] (next fire times, at most 5, empty while paused or completed), last_run: number|null (nominal time of the last fire time handled), last_started_at: number|null, last_workflow_id: string|null, last_outcome: "started"|"skipped"|"buffered"|"missed"|"triggered"|null, running_workflow_id: string|null, runs: number (started), skipped: number, missed: number, buffered: number|null (the fire time held), completed: boolean }`.
`input` and `search_attributes` are masked like payloads. Exactly one of `cron` (five fields, month and weekday names, `@daily` and the like; evaluated in `timezone`, an IANA name, default `UTC`) and `interval_ms` (1000 to 366 days; counts from `start_at` or creation).
`overlap` says what a due run does while the previous is open: `skip` (default), `buffer_one`, `allow_all`, `cancel_previous`. `catchup_window_ms` (default 60000): fire times missed during downtime that are younger are still run, older ones are counted in `missed`. `jitter_ms` delays starts by a fixed amount below it.
`max_runs` stops it after that many started runs (then `completed`). `start_at` and `end_at` bound the fire times (epoch ms or RFC 3339 in requests, epoch ms in answers).

| Route | Role | Audit action | Notes |
|---|---|---|---|
| `GET /workflow-schedules` `?cursor&limit` | viewer | | `{ items: WorkflowSchedule[], next_cursor }`, in creation order |
| `GET /workflow-schedules/:id` | viewer | | `404` unknown |
| `POST /workflow-schedules` | admin | `workflow_schedule.create` | body `{ id, workflow, cron \| interval_ms, timezone?, input?, overlap?, catchup_window_ms?, jitter_ms?, max_runs?, start_at?, end_at?, paused?, search_attributes?, note? }`; `201` with the schedule. `409` id taken, `422` bad cron, zone, id (`[A-Za-z0-9_-]{1,64}`), a workflow that is not registered, an unregistered attribute, or 1000 schedules reached |
| `PUT /workflow-schedules/:id` | admin | `workflow_schedule.update` | the same fields except `id`; fields left out keep their value, `null` clears an optional one (`cron: null` with `interval_ms: 60000` switches kinds). A change to timing recomputes the next fire time from now. Answers the schedule |
| `DELETE /workflow-schedules/:id` | admin | `workflow_schedule.delete` | `204`; runs already started are left alone; `404` unknown |
| `POST /workflow-schedules/:id/pause` | operator | `workflow_schedule.pause` | answers the schedule; idempotent |
| `POST /workflow-schedules/:id/resume` | operator | `workflow_schedule.resume` | continues from now: fire times during the pause are not run |
| `POST /workflow-schedules/:id/trigger` `{ overlap? }` | operator | `workflow_schedule.trigger` | starts a run now, obeying the overlap policy; does not move the next fire time. `{ outcome: "started"\|"skipped"\|"buffered", workflow_id: string\|null }`, `201` when started, else `200`. `409` while the schedule is paused or completed: a schedule that is switched off starts nothing, by hand either (the engine's `force` is never offered to callers); resume it first |
| `POST /workflow-schedules/:id/backfill` `{ from, to, overlap? }` | operator | `workflow_schedule.backfill` | starts a run for each fire time in the range (inclusive). `overlap` is `allow_all` unless given (`skip` and `buffer_one` start fewer when runs are open; `cancel_previous` is refused with `422`, since a backfill must not cancel live runs). A fire time whose run already exists is not started again. `{ from, to, count, runs: string[], existing, skipped }`: `count` and `runs` are the runs *this call* started, `existing` the fire times that already had a run, `skipped` those the overlap policy left out (the audit detail says the same). `to` may not be in the future, the range is at most 366 days and at most 1000 fire times, and with `JOOBQUI_WORKFLOW_RETENTION_DAYS` set `from` may not be older than that many days (a deleted run would be started again) (`422`). `409` while the schedule is paused or completed |
| `GET /workflow-scheduler` | viewer | | `{ in_process: boolean (this API server runs a scheduler), leader_alive: boolean (some process holds the scheduler lease), lease_ms_left: number\|null }`. `leader_alive: false` means nothing is firing schedules |

Create, update and delete are admin because a schedule keeps starting runs with no one present; pause, resume, trigger and backfill are operator
like starting a workflow. Audit rows hold the schedule id and the changed field names, never the input.

### Retention of finished workflows

`GET /workflow-retention` (viewer): `{ enabled, days: number|null, batch, interval_minutes, last_run: { at, removed } | null, total_removed }`. With `JOOBQUI_WORKFLOW_RETENTION_DAYS`
set, the instance holding the retention lease deletes runs that finished before that many days ago, with their history and search indexes, oldest first, in batches (`JOOBQUI_RETENTION_BATCH`) every `JOOBQUI_RETENTION_INTERVAL_MINUTES`.
Open runs are never deleted. Only ended chains are: a run, or a continue-as-new chain whose last run has finished, goes whole once that last run is old enough. In a chain that is still open, runs it has moved on from go once they are old enough, except the run a workflow schedule still follows (the engine keeps that pointer on the newest run of the chain, so the schedule's overlap check keeps working). A pass that removed something records the audit event `workflow.retention` (actor `system`). `last_run` and `total_removed` are shared by all instances. Deletion cannot be undone; the default is off.

### Worker build ids

These need `features.workflow_build_ids` (the joobq-pro library has build ids). A worker names the code it carries (`JOOBQ_PRO_BUILD_ID`); a run is pinned to a
build's **compatibility set** when it starts, its activities go to that set's queue, and only workers of the set run them. The API lists the sets and moves
runs; it never starts or stops workers. **A run whose pinned set has no live worker waits** (it is never run by another build): that is `stalled` below.
Nothing is pinned until a build is promoted for the workflow (or the start names a `build`).

Wire shapes. `WorkflowBuild` is `{ set: string, id: string }` (the set whose workers may run the run, and the build that was current when it was pinned).
`BuildSet` is `{ set: string, builds: string[] (build ids registered in the set), default_for: string[] (workflows whose new runs start on it; "*" = every workflow without a default), current: boolean (true for the set `?workflow` starts on), pinned: number (open runs pinned to the set), workers: number (alive, reported in the last 10 s), backlog: number (activities waiting on its queue), stalled: boolean (backlog > 0 and no worker alive) }`.

| Route | Role | Audit action | Notes |
|---|---|---|---|
| `GET /workflow-builds` `?workflow` | viewer | | `{ items: BuildSet[], truncated: boolean }`: the sets, the one `workflow` starts on first (`current: true`), then the newest builds first, at most 100 (`truncated`; the server reads every set before it cuts, so this is a display limit, not a cost limit). `workflow` is a workflow name or `*`; another value is `422`. `429` + `Retry-After` beyond 60 calls a minute per client |
| `GET /workflow-builds/pinned` | viewer | | `{ items: [{ set: string, pinned: number }] }`: only the sets that still hold open runs; drain a set (stop its workers) when it is no longer listed. Same throttle as the list |
| `POST /workflow-builds/:build/promote` `{ workflow }` | admin | `workflow_build.promote` (target `<build>`, detail `workflow <name>`) | new runs of `workflow` (a registered workflow name, or `*` for every workflow without a default of its own) start on the set of `build`. Answers `{ build, set, workflow }`. `404` unknown (or retired) build, `422` a workflow name that is not registered or a bad build id. Runs already open keep their pin |
| `POST /workflow-builds/:build/retire` `{ force? }` | admin | `workflow_build.retire` (detail `force` when forced) | retires the build for good (it cannot be registered or promoted again; stop its workers afterwards). `204`. `409` with code `build_in_use` and `details { pinned: number, workflow: string\|null }` while it is the last build of its set and the set is some workflow's default (`workflow` names it) or has `pinned` open runs. `force: true` retires it anyway (not when the build is a workflow's default: still `409`); the pinned runs then wait for a worker until they are re-pinned. `404` unknown build, `422` a `force` that is not true/false. Not undoable. A critical audit action: an intent row is written first, and `503` if it cannot be written |
| `POST /workflow-builds/:build/repin` `{ to?, limit? }` | admin | `workflow_build.repin` (detail `to <build>` or `to each workflow's default`, and `moved <n>`) | drains the set of `build` (a retired build's set id works too): re-pins up to `limit` (1 to 200, default 100) of the open runs pinned to it onto the build `to`, or each run's own workflow default when `to` is left out (a run whose workflow has no default stays). Answers `{ from, to: string\|null, moved: number, skipped: number, remaining: number }`: `moved` runs were re-pinned, `skipped` were left where they are (their workflow has no default build to go to, or the run is gone), `remaining` is the number still pinned to the set, skipped ones included. **Call again only while `moved` is above 0**: stopping on `remaining: 0` is not enough, and `remaining` above 0 with `moved: 0` means the rest needs a `to` or a promoted default. `422` unknown `to`, a `to`, `build` or `limit` of the wrong type (a value that is present must be a non-empty string, or a whole number for `limit`; it is never read as "the default"), `429` + `Retry-After` while another bulk re-pin runs on this server (one at a time) |
| `POST /workflows/:id/repin` `{ build?, cascade? }` | admin | `workflow.repin` (target the run id, detail `to <build>` or `to default`, `cascade`) | pins the open run (the chain's open run) to `build`, or to its workflow's default when left out; its waiting activities are re-sent to the new set. `cascade: true` also re-pins the children it waits for. Answers `{ id, moved: boolean, build: WorkflowBuild\|null }` (`id` is the run that was re-pinned, the chain's open run; `moved: false`: it was already there). `404` unknown run, `409` the run has finished, or it has no default to move to, `422` unknown `build` or a `build`/`cascade` of the wrong type |

**Why admin.** A re-pin is the operator's statement that the target build can carry the run's history; the engine does not check it, and a wrong one makes the run fail or wait. Promote and retire change where every new run goes. Plain `start` with a `build` is operator: it chooses a registered build for one run.

- **`POST /workflows`** also takes `build?: string` (a registered build id): the run is pinned to that build's set instead of the workflow's default. `422` for an unregistered or retired build. Starting an id that already exists is still a no-op (`200`).
- **`GET /workflows`** takes `?build=<build id or set id>`: only runs pinned there. Like `name` and `search` it looks at the newest 1,000 runs of the chosen status, and it cannot be combined with `eq`/`range`/`prefix` (`422`).
- **`WorkflowSummary`** and **`WorkflowDetail`** carry `build: WorkflowBuild|null` (null: not pinned, any worker runs it). `WorkflowDetail` also carries `build_status: { workers: number, backlog: number, waiting: boolean }|null` (null when the run is not pinned or the data store could not say); `waiting` means the run is open and no worker of its set is alive: show "waiting for a worker of build `<id>`".
- **`POST /workflows/:id/query`** `{ name: "build" }` answers `{ result: { pinned: boolean, set?, build?, workers?, backlog?, waiting? } }`.
- **History.** `workflow_started` data may carry `build_set` and `build_id` (null or absent: not pinned). A new event `build_pinned` (data `{ build_set, build_id, previous_set }`; the first two null when the run was unpinned) records every re-pin.
- **Rolling deploys.** A process from before this feature cannot read `build_pinned`. Upgrade every process (workers, orchestrators, the API server, anything that loads histories) before the first `promote` or `repin`; pinning at start only adds fields older code ignores. Retiring cannot be undone.
- Limits worth showing: workers report every 3 s and count as alive for 10 s, so a hung worker that still reports counts as alive; runs started before build ids were turned on are not pinned and are not listed in `pinned`.

### Cancellation scopes

These need `features.workflow_scopes`. A **scope** groups steps (`scope` on a step, declared in the definition) that can be cancelled as a unit while the rest of the workflow goes on; a **`non_cancellable`** scope is shielded cleanup that still runs when the workflow itself is cancelled, times out or fails.

- **`Step`** (in `steps` and `compensations` of the detail) gains `scope: string|null`, and its `status` gains the value **`cancelled`** (its scope was cancelled before it finished; its output is null; a cancelled step counts as finished, so it counts in `steps_done`). A step that completed and was then compensated stays `completed`.
- **`WorkflowDetail.scopes: WorkflowScope[]`**, in the definition's order (a run whose definition is unknown shows only the scopes its history mentions):
  `{ id, non_cancellable: boolean, timeout_ms: number|null (counted from the scope's first running step), status: "not_started"|"running"|"completed"|"cancelling"|"cancelled", steps: string[] (step ids), started_at: number|null, closed_at: number|null, cancel_reason: string|null (free text, masked), cancel_trigger: "cancel"|"timeout"|null (set once cancelling), compensation_incomplete: boolean (a compensation failed, so the scope ended without undoing everything), failed_compensation: string|null (the step id whose compensation failed) }`. `cancelling` means steps are being stopped and completed ones compensated. A scope still `cancelling` when the workflow ends reads `cancelled`.
- **`POST /workflows/:id/scopes/:scope/cancel`** `{ reason? }` (operator; audit `workflow.scope_cancel`, target `<id> <scope>`, detail the reason with secret-looking `key=value` pairs masked, at most 200 characters). Not-yet-started steps are cancelled, running timers dropped, running child workflows asked to cancel, activities already executing are waited for, then the scope's completed steps that have a compensation are undone, newest first. `reason` is at most 500 characters and is stored in the history masked. `204`. `404` unknown run or a scope the run's definition does not have, `422` with code `scope_not_cancellable` for a `non_cancellable` scope, `409` when there is nothing to cancel: the workflow has finished or is being cancelled, or the scope has finished or is already being cancelled (asking twice is safe).
- **History events** (all are masked like any event): `scope_started` `{ scope_id }`; `scope_completed` `{ scope_id }`; `scope_cancel_requested` `{ scope_id, reason, trigger: "cancel"|"timeout" }`; `scope_cancelled` `{ scope_id, compensated: boolean, compensation_incomplete: boolean, failed_compensation?: "compensate:<step id>" }`; `step_cancelled` (with `step_id`, `attempt?`) `{ scope_id, reason: "scope_cancelled" }`. `step_scheduled` data may carry `scope` and `shielded`. They arrive on `/stream` as `history.appended` like every event; the console's time travel must fold `step_cancelled` into the step status `cancelled`.
- **Bulk operations** (`terminate`, `cancel`, `signal`, `redrive`) act on whole runs and are unaffected by scopes; a bulk `cancel` of a run with a shielded scope runs the shielded cleanup first, so the run ends later.
- Limits: a scope is a flat group (no nesting, a step belongs to one scope); cancelling a scope waits for activities already executing (bounded by their own `timeout_ms`, 10 minutes by default); it does not cancel updates in flight.

### History archive

These need `features.workflow_archive`, which is `true` only while `JOOBQUI_WORKFLOW_ARCHIVE_DIR` is set on the server that answers. With it, `JOOBQUI_WORKFLOW_RETENTION_DAYS` exports every run to the archive (a gzip JSON file per run) **before** it deletes it; a run that cannot be archived stays in Redis. Without the flag the three routes below answer `404 not_found` ("not configured") and the console should show an explanation.

By default (`JOOBQUI_WORKFLOW_ARCHIVE_REDACT` unset or true) the archive holds events with secret-looking keys and error texts masked (the same masking the console applies) and a state stripped of every input, output, error, signal and search attribute: `redacted: true`. **A redacted archive cannot be replayed.** With `JOOBQUI_WORKFLOW_ARCHIVE_REDACT=false` the files hold the payloads as they were (the API still masks what it returns) and replay works.

| Route | Role | Audit action | Notes |
|---|---|---|---|
| `GET /workflow-archive` `?cursor&limit` | viewer | | `{ items: [{ id: string, archived_at: number, bytes: number, unreadable: boolean }], next_cursor }`, newest archived first. `id` is the run id; **`unreadable: true`** marks a file whose header cannot be read (its `id` is a `?<digest>`): show it as damaged and do not link to it. Paging is by position in the directory listing, so a run archived (or dropped) while you page can shift later pages by one entry; `503` when the archive cannot be listed. `429` + `Retry-After` beyond 60 calls a minute per client (listing reads the archive directory) |
| `GET /workflow-archive/:id` `?after_seq&limit` | viewer | | `{ id, archived_at, redacted: boolean, summary: { name, def_hash, status, run, root_id, continued_from, continued_to, parent_id, started_at, closed_at, events: number }, detail: WorkflowDetail\|null (the final state in the shape of `GET /workflows/:id`, always without payloads: `input`, `output`, `failure`, step `input`/`output`/`error`, `attributes` and update data are null or empty, whatever the archive kept; read them from `events`; null when no state was kept), events: HistoryEvent[], events_total: number, next_after_seq: number\|null }`. `events` are the history events with `seq` greater than `after_seq` (default 0), at most `limit` (1 to 500, default 200) and at most about 2 MB, masked; an event whose data is over 128 KiB comes with `data: { "$truncated": <bytes> }`; send `next_after_seq` as `after_seq` for the next page. `404` for an id with no archived copy, `503` with message "This archived run cannot be read" for a file that is damaged or over the size limit (do not retry), `422` a bad `after_seq`. `429` beyond 60 reads a minute per client or while 2 archive reads/replays are already running |
| `POST /workflow-archive/:id/replay` | operator | `workflow_archive.replay` (target the run id) | replays the archived history against the definition registered now, like `POST /workflows/:id/replay` (same `ReplayView` answer, `ok: false` is `200`, same limits: `422 history_too_large` over 20000 events or about 8 MB, `429` while 2 heavy calls run). `409` with code `archive_redacted` for a redacted copy, `404` no archived copy or a workflow that is not registered, `503` as for the read. Changes nothing |

- **`GET /workflow-retention`** gains `archive: null | { enabled: boolean (= configured_here), configured_here: boolean (this instance has JOOBQUI_WORKFLOW_ARCHIVE_DIR), configured_cluster: boolean (some instance has run a pass with an archive; sticky until the Redis key is deleted), redacted: boolean|null, max_runs: number|null (oldest files are dropped beyond it), max_bytes: number|null (a run larger than this is not archived and stays in Redis), runs: number|null (files now; refreshed every 15 s) — these four are null when `configured_here` is false —, archived_total: number (runs archived by retention, all instances), failures: number (runs **currently unarchived** and still in Redis, as the last instance to run a pass saw them: it clears when the run is archived or deleted), recent_failures: [{ id, message, at }] (the same runs, at most 100, newest last; message masked, cut to 300 characters and without paths), skipped_passes: number (passes an instance without an archive skipped) }`. Every instance answers the same figures: they are written to Redis by the instance that held the retention lease. `archive` is `null` only when no instance has an archive. **If `configured_cluster` is true and `configured_here` is false**, this instance's retention passes are skipped (nothing is deleted, an error is logged, a `workflow.retention` audit row with outcome `failure` is written and `skipped_passes` counts it): show a warning. A run that can never be archived (over `max_bytes` or `max_events`, 100000) is reported once and then skipped; it is kept for ever until someone deletes it by hand, so a growing `failures` is a reason to raise `JOOBQUI_WORKFLOW_ARCHIVE_MAX_BYTES` or to look at the run.
- **Audit.** `workflow.retention` rows: the detail says `archived` when an archive is configured; a pass that leaves runs unarchived writes one more row (outcome `failure`, `N runs left in Redis because they could not be archived`); a skipped pass writes a row with outcome `failure`.
- **Metrics.** `joobqui_workflow_archived_total` (counter) and `joobqui_workflow_archive_failures` (gauge: runs currently unarchived as the last lease holder saw them), both only where an archive is configured; `joobqui_workflow_retention_skipped_total` (counter) always.
- Limits: the archive is a directory on the disk of the instance that runs retention; with several instances each keeps its own files (use one shared, persistent volume, or one instance, for a complete archive; on Fly a volume belongs to one machine, so run retention on one). The archive's size settings are bounded: `JOOBQUI_WORKFLOW_ARCHIVE_MAX_RUNS` 1 to 200,000 and `JOOBQUI_WORKFLOW_ARCHIVE_MAX_BYTES` 65,536 to 67,108,864. Not done: archiving on close (it happens when retention deletes), restoring an archived run into Redis, searching the archive, and the live routes (`GET /workflows/:id`) falling back to it.

### Polyglot SDK Gateway (`/api/v1/sdk/*`)

The embedded Polyglot SDK Gateway allows thin generated SDKs (`Go`, `Ruby`, `Python`, `Java`, `Rust`, `TypeScript`, `PHP`, `.NET`) to produce jobs/workflows and execute tasks without direct Redis credentials or knowledge of JoobQ's Lua scripts. In `joobqui-selfhosted`, `/api/v1/sdk/*` authenticates locally in constant time via `Authorization: Bearer <JOOBQUI_SDK_TOKEN>` (zero SaaS network dependency on the data plane). Queue and workflow management operations (pause, resume, redrive, cancel, terminate, concurrency resizing) are intentionally excluded from `/api/v1/sdk/*` and enforced automatically by the gateway when claiming and heartbeating tasks.

| Route | Role | Audit action | Notes |
|---|---|---|---|
| `GET /sdk/openapi.json` | public | | OpenAPI 3.1 document describing only the 15 `/api/v1/sdk/*` operations |
| `POST /sdk/jobs` `{ queue, job_type, payload?, context?, jid?, max_retries?, delay_ms?, encrypt_fields?, unique_key?, unique_ttl_ms?, expires_ms?, timeout_ms? }` | operator | `sdk.job.enqueue` | `201 { jid, queue, status }`; seals `encrypt_fields` with `JOOBQUI_PAYLOAD_KEYS` and propagates per-request `context` (`tenant_id`, `user_id`, `locale`, `request_id`, `traceparent`). `expires_ms` sets the job's lifetime (else JoobQ's configured `expires`); counted from when the job is due; a job still waiting when it expires is dead-lettered (`JobExpired`) instead of handed out; `timeout_ms` bounds each run from its claim (the lease ends at it at the latest, then the run fails as `JobTimeout`, spending a retry). A failed job that may retry is re-enqueued through the delayed set with JoobQ's exponential backoff (2^attempt s, capped at an hour), not straight back onto the queue |
| `POST /sdk/schedules` `{ name, kind: "job" \| "workflow", cron \| every, timezone?, queue?, job_type?, payload?, max_retries?, encrypt_fields?, unique_key?, workflow?, input? }` | operator | `sdk.schedule.register` | `200 { id, name, kind, created }`. Registers a code-declared schedule, idempotent by name (re-registering the same name replaces it, like a blueprint). A `job` schedule fires onto `queue` (any SDK worker claims it) through the schedule runner; a `workflow` schedule creates an engine workflow schedule whose scheduled runs reach an SDK worker. Exactly one of `cron` or `every` (e.g. `"5 minutes"`). Editing, pausing and deleting a schedule stay admin-only in JoobQUI's own API (`/api/v1/schedules`, `/api/v1/workflow-schedules`); this route only registers |
| `POST /sdk/jobs/batch` `{ jobs: [ <what POST /sdk/jobs takes> ] }` (1 to 500) | operator | `sdk.job.enqueue_batch` (one row: `N jobs`, the queues) | `201 { jobs: [{ jid, queue, status }] }`, one per job in order (`enqueued`, `scheduled`, or `deduplicated` with the earlier jid). Each job is stored as `POST /sdk/jobs` stores it (sealed fields sealed, a delay parks it); one pipeline for the batch. `422` names the first invalid job (`jobs[3]: queue is required ...`) and stores none |
| `POST /sdk/workflows` `{ name, input?, context?, id?, search_attributes?, build? }` | operator | `sdk.workflow.start` | `201 { id, created, status }`. Starts an engine run of the newest definition of `name` (for an SDK workflow, the one compiled from its newest blueprint); the engine conducts it and every step's task carries the per-request `context`. `422` for a name nothing registered, or a `build` for an SDK workflow (its steps go to its blueprint's task queue) |
| `POST /sdk/workflows/:id/signal` `{ name, payload? }` | operator | `sdk.workflow.signal` | `200 { id, accepted }` |
| `POST /sdk/workflows/:id/updates` `{ name, input?, update_id?, wait_ms? }` (Pro) | operator | `workflow.update` | `200 { update_id, name, status, result, error, reason, message }` (completed, rejected or failed), `202` with status `accepted` when the handler did not answer within `wait_ms` (100 to 30000, default 10000); a reused `update_id` answers the first outcome |
| `POST /sdk/blueprints` `{ name, sdk_language, worker_id?, blueprint: { version?, task_queue?, timeout_ms?, queries?, continue_as_new?, changes?, updates?, nodes } }` | operator | `sdk.blueprint.register` | `200 { name, blueprint_hash, created, definition }`. A worker's workflow structure (nodes `step`/`wait_for`/`timer`/`child`/`parallel`/`sequence`/`scope`, the `${...}` references of each step input, retry and step limits, `after`, `only_if`, `gate`, compensation, queries, changes, update handlers; `templates/sdks/CONTRACT.md` has every field), versioned by the SHA-256 of its canonical JSON and kept in Redis under `joobqui:sdk:blueprints:<name>`. A known hash is a no-op (`created: false`); a new one is kept beside the old ones and is compiled into an engine definition of its own (`definition`; its steps go to the blueprint's `task_queue`) so runs keep the version they started on. `422` for a reference to an unknown step, a duplicate name, a query named `state`/`steps`, a literal in a template input, a nested scope, a gate on an unknown change or one no version can match, an invalid update handler, or a construct the engine cannot run; `409` when a Crystal workflow has that name. The console then shows an SDK run's steps from it and `POST /workflows/:id/query` answers its queries |
| `POST /sdk/workers/register` `{ worker_id, sdk_language, sdk_version?, service_name?, team?, host?, pid?, task_queues, concurrency?, active_leases?, poll_latency_ms?, delivery_mode?, callback_url? }` | operator | | Registers or heartbeats a polyglot worker in `JoobQ::WorkerRegistry` (`delivery_mode` must be `"poll"`, the default: long-poll is the only delivery and `"push"` is refused with 422; `callback_url` is ignored) |
| `POST /sdk/workers/:id/deregister` | operator | | Removes a polyglot worker from `JoobQ::WorkerRegistry` |
| `POST /sdk/tasks/poll` `{ worker_id, task_queues, max_tasks?, timeout_ms?, lease_ttl_ms? }` | operator | | Claims due jobs and the workflow steps the engine sent to those queues (`wf_activities:<queue>`), from unpaused queues respecting desired concurrency, and decrypts sealed fields. Each task has `kind` (`job`, or `activity`/`compensation`/`update` for a step), `context`, and for a step `workflow_id`, `step_id`, `checkpoints` (the outputs of the run's completed steps, for resolving the step's references) and `heartbeat_ms` |
| `POST /sdk/tasks/heartbeat` `{ worker_id, lease_ttl_ms?, leases: [{ token }] }` (at most 500) | operator | | Renews every lease named, each as the single-lease route would: `200 { leases: [{ lease_token, cancel_requested, lease_until_ms, error }] }`; a lease that is gone or another worker's has `error: { status, code, message }` (`not_found`, `lease_owner_mismatch`) and the others are renewed |
| `POST /sdk/tasks/:token/heartbeat` `{ worker_id, lease_ttl_ms? }` | operator | | Extends the task lease (for a step it is also the handler's heartbeat, which `heartbeat_ms` waits for) and returns `{ cancel_requested, lease_until_ms }`; `404` once the lease has passed |
| `POST /sdk/tasks/:token/complete` `{ worker_id, output? }` | operator | | Completes a job, or reports a step's output to the engine: `{ lease_token, status }`, `completed`, or `stale` when the engine no longer waited for that attempt |
| `POST /sdk/tasks/:token/fail` `{ worker_id, error_class, error_message, retryable?, sdk_language?, stack_frames?, raw_stacktrace? }` | operator | | Reports a step's failure to the engine with `stack_frames` (its retry policy decides; `retryable: false` ends it), or retries a job with backoff and moves an exhausted one to `JoobQ::DeadLetterQueue` |
| `POST /sdk/tasks/ack` `{ worker_id, items: [{ token, outcome: "complete" \| "fail", output?, error_class?, error_message?, retryable?, sdk_language?, stack_frames?, raw_stacktrace? }] }` (1 to 100) | operator | | Settles each lease as `complete` or `fail` would, with the same checks: `200 { results: [{ lease_token, status, error }] }`, `status` being what that route answers (`completed`, `stale`, `retrying`, `failed`, `dead`) or `error` with `{ status, code, message }` (`not_found` for a lease that is gone or settled, `lease_owner_mismatch`, `invalid_request` for an item without `error_class`/`error_message` or an unknown `outcome`); that item is not settled, the others are. `422` for an empty or larger batch |

**Leases and delayed jobs.** The engine conducts every SDK workflow run: its waits, timers, retries and compensation happen in the engine, and a worker only runs the steps it is sent. A background sweeper in every instance (every 250 ms; each change is claimed atomically) takes back leases and promotes delayed jobs. A waiting long poll (`timeout_ms`) answers as soon as a task arrives on one of its queues: the instance that queued it wakes its own polls and publishes on `joobqui:sdk:notify:<queue>`, which every instance listens to, and JoobQ's `job.enqueued` events (`joobq:events:live`) wake them too; a poll also looks at Redis every second, so a lost notification only delays a task. A lease that is not renewed before `lease_until_ms` is taken back: the task is queued again with one retry used (attempt + 1), a job with no retry left goes to the dead letter queue as `LeaseExpired`, and a step's attempt is failed as `LeaseExpired` for its retry policy to decide; a late `complete` or `fail` for that lease answers `404`. Due delayed jobs (`delay_ms`) are promoted by the same sweeper, so they run without a Crystal `--worker` process. Sealed fields keep their JSON type (a string of digits stays a string). The contract every SDK implements is `templates/sdks/CONTRACT.md`; `script/sdk-conformance` checks it in every language.

**SDK blueprints and queries.** An SDK worker registers its workflows' blueprints when it starts, before it registers itself. For a run started after its version was registered, `GET /workflows/:id` lists the blueprint's steps in `steps` (all of them, also those that have not run, each with `depends_on` from the blueprint's order, `kind` `activity`/`signal`/`timer`/`child_workflow`, `signal`, `activity` (`<workflow>/<step>`) and `max_attempts`), `steps_total` counts them and `queries` adds the blueprint's query names. `POST /workflows/:id/query { name }` answers such a query on the server from the run's input and its steps' outputs (`${input...}`, `${steps.<step>.output...}`, the step-input rules): `null` for a step that has not run, `404` for an unknown name, no worker involved.
