# Console ⇄ server contract (`/api/v1`)

Same origin; session cookie or `Authorization: Bearer`. Mutations need `X-Requested-With: joobqui`.
Errors: `{ "error": { "code", "message", "details", "request_id" } }`; `401` means sign in. Lists:
`{ "items": [...], "next_cursor": string|null }`, `limit ≤ 200`.

| Method & path | Purpose |
|---|---|
| `GET /capabilities` | `api_version`, `versions`, `features{…}`, `sign_up` (`"open"`, `"invite"` or `"closed"`: who may create an account), `limits` |
| `GET/POST/DELETE /session` | current session `{user, expires_at, role}` / login `{user,password}` (answers the same shape; the console then calls `GET /session` so the role it shows is the one the server enforces) / logout. `role` is `"viewer"` (read only), `"operator"` (also changes queues, dead letters and workflows) or `"admin"` (also manages users, a later feature) |
| `POST /accounts` `{email,username,password,invite?}` | create an account (`201 {user}`, the email it signs in as; `422` when refused, with the reasons in `message`); it signs in afterwards through `POST /session`. Governed by `JOOBQUI_SIGNUP`: `closed` (the default) answers `403 sign_up_closed`; `invite` needs a one-use `invite` code (`403 invite_required` without a valid one; a code is kept when the sign-up it was used for is refused); `open` lets anyone in |
| `POST /password/forgot` `{email}` · `POST /password/reset` `{token,password}` | public. Forgot always answers `202 {message}` (the same for every address); reset answers `204`, or `422` when the link is stale or the password too weak |
| `POST /email/resend` `{email}` | public; mails a new confirmation link to an account that still waits for one. Always `202 {message}`, the same for every address |
| `POST /email/verify` `{token}` | public; activates an account made while `JOOBQUI_REQUIRE_EMAIL_VERIFICATION` is on (`204`, or `422` for a stale link) |
| `GET /workflows` `?status&name&search&cursor&limit` | list; `name` is exact, `search` is a case-insensitive substring of id or name |
| `POST /workflows` `{name,input?,id?}` | start |
| `GET /workflows/:id` · `GET /workflows/:id/history?after_seq` | detail (with steps) · events |
| `POST /workflows/:id/signal` `{name,payload?}` · `…/query` `{name}` | signal · read-only query |
| `POST /workflows/:id/terminate` · `…/cancel` `{reason?}` | end now · cancel with compensation |
| `POST /workflows/:id/steps/:step/retry` | re-run a failed activity step |
| `POST /workflows/:id/redrive` | start a new run with the same name and input as a failed/terminated/cancelled/timed-out one; returns the new run (`409` otherwise) |
| `GET /queues` · `POST /queues/:n/pause\|resume\|clear` · `PUT /queues/:n/concurrency` `{concurrency}` | queues |
| `GET /dlq` `?queue&cursor&limit` · `POST /dlq/redrive` `{jids}` · `POST /dlq/purge` `{jids}\|{queue,all:true}` | dead letters; bulk calls return `{succeeded,missing,unredrivable,conflicted}` |
| `GET /workers` | registered worker nodes |
| `GET /schedules` · `GET /schedules/:id` · `POST /schedules/:id/pause\|resume` · `POST /schedules/:id/run` | configured cron and interval schedules `{id,name,kind,expression,timezone,job_class,queue,args,paused,paused_by,next_runs,last_run,problem}`; pause and resume answer the schedule, `run` answers `202 {job_id,queue,schedule}` (`429` + `Retry-After` when limited, `422` for a schedule that cannot run). Needs `features.schedules` |
| `GET /telemetry/summary?window=1m\|15m\|1h\|24h\|7d` `&queue=` | KPIs + series; with `queue`, `latency` and `kpis.p99_ms` are that queue's (empty / null when it ran no job in the window or does not exist) while throughput and the other numbers stay system-wide; the reply lists `queues` that have run jobs since the server started (at most 20, then `(other)`) and echoes `queue`. Needs `features.latency_by_queue`. The `metrics.tick` event carries `latency` (all queues together) and `latency_by_queue` (`{queue: {p50,p95,p99}}` for each queue that ran a job in the last minute, `(other)` included once more than 20 queues are in use); a chart of one queue takes its live points from there, and a queue missing from it ran nothing lately. Older servers send no `latency_by_queue`. |
| `GET /alerts` · `GET /alerts/active` · `GET /alerts/history?limit` · `GET /alerts/options` | alert overview `{summary, active[], pending[], recent[]}` · firing/acknowledged alerts · resolved ones, newest first · the metrics, operators and severities a rule may use. Times are Unix ms. Rules are checked every 30 s by the server; there is no event for alerts, so the console polls every 15 s |
| `GET /alerts/rules` · `POST /alerts/rules` `{name,metric,operator,threshold,severity?,duration_seconds?,description?}` · `PUT /alerts/rules/:id` `{enabled}` · `DELETE /alerts/rules/:id` | rules (operator to change; `422` for an unknown metric or a `queue`, since rules apply to the whole system; `builtin` marks the library's own rules, which come back as defined after a restart) |
| `POST /alerts/:id/acknowledge` | operator; `404` unless the alert is active |
| `GET/POST /notification-channels` · `GET/PUT/DELETE /notification-channels/:id` · `POST …/:id/test` | **admin only, reads included.** Channels `{name, kind: email\|slack\|pagerduty\|webhook, enabled, min_severity, email?, url?, secret?}`. Answers carry `url_host` and `has_secret` only: the URL and key are never returned, and an update that leaves them out keeps them (`secret: null` clears the key). `url` must be https and may not resolve to a private, loopback or link-local address (`422`). `test` sends a sample alert once and answers `{ok, attempts, status, error}` (a failed send is `200 ok:false`; a channel can be tested once every 5 s, else `429`). **Webhook deliveries** are JSON `{event: fired\|resolved\|test, sent_at, alert}` with `X-JoobQUI-Delivery: <event>:<alert id>` (use it to drop repeats) and, when a secret is set, `X-JoobQUI-Timestamp` and `X-JoobQUI-Signature: sha256=<hex HMAC-SHA256 of "<timestamp>.<raw body>" keyed by the secret>`. A receiver must recompute the HMAC over the raw body, compare in constant time, and reject a timestamp more than about 5 minutes from its clock. Slack text has `& < >` escaped; PagerDuty events use the alert's rule as `dedup_key` so a resolve closes its trigger |
| `GET /stream` (WebSocket, `?since=<id>`) | envelope `{v:1,id,ts,type,data}`; types in `types/events.ts` |
| `GET /jobs?state=waiting\|delayed\|retrying\|processing` `&queue&cursor&limit` · `GET /queues/:n/jobs` | jobs as `{items,next_cursor,total,truncated}`; `waiting` needs `queue` (next to run first), `processing` takes it as a filter, `delayed`/`retrying` are one set for every queue, so `queue` with them is `400`. `retrying` is picked out while reading the delayed set from a position: its cursor is that position, a page reads at most 5 000 entries (`truncated: true` when that ended it early, the cursor carries on), and `total` is `null`. Each item has `state`, `status`, `retries`, `scheduled_at`, `error`, `size`, `truncated` and the stored `job` as JSON, shortened to its small top-level fields when over 16 KB. Values of keys that look secret (password, passwd, secret, token, api_key, apikey, authorization, cookie, credential, private_key; any case, any depth) and `key=value` pairs of those names inside error text are `"[redacted]"`, here and in `/dlq` and the exports. Dead jobs stay at `/dlq`. |
| `GET /jobs/:jid` | the job wherever it is (searches delayed and dead jobs, then each queue's processing and waiting lists from the tail, at most 20 000 entries in all; `404` with `details.searched_all=false` when it stopped before reading everything) |
| `POST /jobs/retry` · `POST /jobs/delete` `{state,queue?,jids}` (≤ 500) · `POST /jobs/:jid/retry` · `DELETE /jobs/:jid` | operator. Retry runs delayed/retrying jobs now and re-drives dead ones; waiting and processing jobs come back as `unsupported`. Delete refuses processing jobs (`unsupported`: a worker would put them back). A queue the console does not know is `unsupported` for run-now. Bulk calls return `{succeeded,missing,unsupported,conflicted,unsearched}`; `unsearched` are jids the search gave up on at its limit (not `missing`: they may exist); the single-job forms find the job first and return the same shape |
| `GET /export/queues` · `GET /export/dlq` `?format=csv\|json&queue&limit` | file download. Dead-letter exports hold at most 10 000 entries and 10 MB of JSON, newest first, and say so with `X-Export-Truncated: true` (JSON: `truncated`). CSV has no payloads, and texts starting with `=` `+` `-` `@` (or tab/CR) get a leading apostrophe |
| `POST /session/mfa` `{challenge,code}` | public. The second step of a sign-in for an account with two-factor authentication: `POST /session` answered `401` with code `mfa_required` and `details {challenge, expires_in: 300}`; send that challenge with a six-digit code from the app, or a recovery code. A challenge works once and survives five wrong codes (`401 mfa_challenge_invalid` after that: enter the password again); `401 mfa_code_invalid` for a wrong or reused code; `429` + `Retry-After` when the account or client has tried too often. Answers like `POST /session`. A session of an account whose role must have a second factor (`JOOBQUI_MFA_REQUIRED_ROLES`) and has none carries `mfa_enrolling: true` in `GET /session`, and every route but `GET /session`, `DELETE /session`, `GET /mfa`, `POST /mfa/setup` and `POST /mfa/enable` answers `403 mfa_enrolment_required` |
| `GET /mfa` · `POST /mfa/setup` · `POST /mfa/enable` `{code}` · `POST /mfa/disable` `{code,password}` · `POST /mfa/recovery-codes` `{code}` | the signed-in account's two-factor authentication (a session, not a token: `403 mfa_needs_session`). Status `{enabled, recovery_codes, required, pending_setup}`. `setup` answers `{secret, uri}` (base32 secret and `otpauth://` address, shown once; `409` while it is on). `enable` takes a code from the app and answers `{recovery_codes: [10 codes]}`, shown once. `disable` needs the password and a code or recovery code (`403 mfa_required_for_role` where the role must have it). `recovery-codes` replaces all ten after a valid code. Wrong codes are `401 mfa_code_invalid`; too many are `429` |
| `POST /users/:id/mfa/reset` | admin. Removes the account's second factor and recovery codes and ends its sessions; answers `{reset, sessions_ended}`. Recorded as a critical action (`mfa.reset`) |
| `GET /auth/oidc/start` · `GET /auth/oidc/callback` `?code&state` | public, for browsers: `start` redirects to the identity provider (authorization-code flow with PKCE) and sets a short-lived cookie that ties the flow to the browser; the provider sends the browser to `callback`, which signs the person in and redirects to `/ui/`, or to `/ui/login?sso_error=<denied\|unverified\|unavailable\|failed>`. `GET /capabilities` carries `sso: {enabled, name, only}`: the sign-in page shows "Sign in with `name`" when enabled, and `only` means passwords work for admins only |

Types for every payload live in `types/`; the mock driver is the executable reference.

## Server semantics

**Authentication.** Two ways in: `Authorization: Bearer <token>` (the server keeps only SHA-256 hashes, in
`JOOBQUI_API_TOKENS`, compared in constant time), or the console's signed-in session cookie. Only
`GET /capabilities`, `POST /session` and `POST /accounts` are public (unless sign-up is closed, every attempt to create an account counts against
the client: after ten in ten minutes it gets `429 rate_limited`). A cookie (or a login) must send `X-Requested-With: joobqui` on every
state-changing request (a cross-site form cannot set it); bearer tokens are exempt. Sign in with `POST /session`
`{user, password}`, where `user` is the email of an account (the accounts `POST /accounts` creates). `401` always means "sign in", never a redirect. After five
failed attempts for one user from one client, further attempts get `429 rate_limited` with `Retry-After` (seconds) until
the oldest failure is five minutes old. Browser sessions are the app's signed cookies: they stop working an hour
after sign-in, and signing out revokes the session on the server, so a cookie someone copied
stops working too. `POST /session` answers with the name the account signs in as, the same one `GET /session` reports.
Callers who are not signed in get `401` for every path, existing or not, before any routing happens. Revocations
live in Redis (`joobqui:revoked:<session id>`, kept until the session would have expired anyway). If Redis cannot be asked,
a request that carries a session is answered `503` and the session is left as it is (it is not signed out by an outage); a
sign-out that cannot be recorded is an error, not a success. Revocation is per session; changing an account's password (`AccountService#update`) also ends every session that signed in at or before that moment (no API call or console page changes passwords yet). A Redis that evicts keys under memory pressure can forget a revocation (use a `noeviction` or
`volatile-*` policy for it).

**Accounts.** `POST /accounts` `{email, username, password}` needs no sign-in, but a browser must send the `X-Requested-With`
header. The email is stored trimmed and lower-cased, and is what the account signs in with and what `201 {user}` reports. A
password needs 8 or more characters (at most 72 bytes, bcrypt's limit; a longer one is a `422`) with upper and lower case letters, a digit and a special character; a username is 3 to 30 letters,
digits or underscores. A refusal (a weak password, a taken email, a missing field) is `422 invalid_request` with the reasons in `message`.
Where sign-up is not closed, every attempt counts against the client, whatever the answer (a refusal says whether an email is taken); the limit is kept in memory, per process, and checked and recorded in one step. A client is the address the connection comes from, so behind a reverse proxy the server must be told which header carries the real one (`JOOBQUI_CLIENT_IP_HEADER`, e.g. `Fly-Client-IP`), or every visitor counts as one client, for sign-in attempts too.
New accounts are active; they sign in afterwards through `POST /session`.

**Errors** are `{error:{code,message,details,request_id}}` and `X-Request-Id` is echoed on every response.
`401 unauthenticated` · `403 forbidden` (`csrf` for the missing header, `origin` for a cross-origin socket) · `403 forbidden_role` (a viewer attempted any state-changing call; the console disables those controls and, if one is still refused, toasts "You need the operator role for that") · `404 not_found` (including a step that is not in the workflow) · `405 method_not_allowed`
(`Allow` lists the methods) · `409 conflict` (a command that no longer applies: the run already finished, the step is
not failed, the run cannot be re-driven; starting an id that belongs to another workflow) · `426 upgrade_required` (`/stream` without a WebSocket) · `429 rate_limited` (sign-in, sign-up) · `503 unavailable` (too many live connections) · `413 payload_too_large` (bodies are capped; see
`limits.max_payload_bytes`) · `422 invalid_request` (the message names the field) · `500 internal_error` for anything
unexpected (logged with the request id; no internals in the response).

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
serves it. Bulk dead-letter calls are idempotent per job: a job is `succeeded` only by the call that removed it, so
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
`GET /audit?actor=&action=&outcome=success|failure|denied&from=&to=&cursor=&limit=` lists audit events newest first
(`{id, at, actor, role, client, action, target, detail, outcome, request_id}`; `actor` and `action` match a substring, case-insensitively; `from`/`to` are unix ms, RFC 3339 or `YYYY-MM-DD`, a date `to` covering that day).
`format=csv|json` answers the whole selection (at most 10,000 events) as a file download instead of a page; an export is itself recorded.
`GET /users` lists accounts; `PUT /users/:id` with `{role}` or `{active}` (one per call) changes one and ends that account's sessions; the last active admin cannot be demoted or deactivated (`409 conflict`).

`GET /users/:id/export` (admin) answers `{account: {id, email, username, role, active, created_at, updated_at}, audit_events: [...], audit_events_truncated, exported_at}`: the account without its password hash and up to 5000 audit events naming it (audited as `user.export`; `404` for an unknown id). `POST /users/:id/erase` (admin, no body) answers `{id, tombstone, revoked_tokens, audit_rows, sessions_ended}` after deactivating the account, ending its sessions, revoking its tokens and replacing its email and username with `erased-<id>@invalid`; it cannot be undone. `409 conflict` for the last active admin, an account already erased, or your own account; `404` for an unknown id.
`GET /tokens`, `POST /tokens {name, role, expires_in_days?}` (answers `201 {token, secret}`: `secret` appears only in this answer), `DELETE /tokens/:id` revokes (`200` with the token, `status: "revoked"`). A token is `active`, `expired` or `revoked`.
Every state-changing call, sign-in (including failures), sign-out and sign-up is recorded; bodies and secrets never are.

**Password reset and email confirmation.** `POST /password/forgot` and `POST /email/resend` answer `202` with the same words and
headers for every address, and send the mail (or not) after answering, so neither the reply nor its timing says whether an account
exists. Each client gets ten requests in ten minutes across `/password/forgot`, `/password/reset`, `/email/verify` and
`/email/resend` (`429` with `Retry-After`, the same for everyone), and each address three reset mails and three confirmation mails an
hour; beyond that the answer is still `202` and nothing is sent. The trade-off: anyone who knows an address can use up its quota, so the
owner's own request within that hour may send nothing (a link already mailed stays good for 30 minutes; every request is in the audit
log). Reset and confirmation tokens are 256 random bits, kept in Redis only as a hash, single-use (claimed atomically) and bound to the
account (a reset token dies when the password changes); a reset link expires after 30 minutes, a confirmation link after 24 hours. Links carry the
token in the URL fragment (`/ui/reset#token=…`). `POST /password/reset` checks the password rules before it uses the token up. If the
password was changed but Redis could not end the account's sessions (after one retry) the answer is `503 sessions_not_ended`: ask for a
new reset. Redis 5 or newer is needed (the sign-in/sign-up/recovery throttles are one Lua script that reads the clock with `TIME` and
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
routes, so it always matches them (`x-required-role` on each operation says the role needed). To get TypeScript types without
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
through the same masking of secret-looking keys and of secrets in error texts. `/joobq/*` answers 404 except the public health
check. `GET /jobs/:jid` is limited to 60 lookups a minute per client (`429`).
