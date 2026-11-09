# Troubleshooting

## 402 pro_required

**What you see.** An SDK call (start or signal a workflow, register a blueprint, `rate_limit`, a client read, a `workflow`
schedule, an enqueue with `unique_mode` `until_executing` or `until_executed`) answers `402` with the code `pro_required`.
The console has no workflow or alert pages.

**Why.** The deployment has no valid JoobQ Pro key, or it had none when the server started. A key issued to another
deployment or organization does not count: the server ignores it and logs a line. Core is unaffected.

**What to do.**
1. `GET /api/v1/capabilities` (no sign-in needed): `features.pro` says whether this server has Pro on.
2. Give the server a key: connected to the portal it arrives with the licence heartbeat (`./joobqui license:refresh` runs
   one). A key set by hand in `JOOBQ_PRO_LICENSE` or `JOOBQ_PRO_LICENSE_FILE` is used only if it was issued to this
   deployment's organization, in practice its 14-day trial key.
3. Restart the web process if it started before it had the key: it turns its Pro features on when it starts (a first
   start checks in for the key first).
4. `joobqui-selfhosted --worker` processes get the Pro key from the web process, with no restart: a worker that joined
   with a token (Settings → Workers) in the bundle it fetches every minute, a worker that shares the web process's
   `/data` volume through Redis (every minute until it has one, then every 15 minutes). A worker with neither runs Core
   only: see [Workers](/operate/workers#crystal-workers).

See [Licensing: Core and Pro](/evaluate/licensing).

## 402 paid_license_required (licence expired)

**What you see.** The console and the operations routes of `/api/v1`, and `/metrics`, answer `402 paid_license_required`.
Workers keep running.

**Why.** The deployment licence is unpaid, expired, unverifiable or the deployment is disabled in the portal. The SDK
gateway is not gated by the licence.

**What to do.** `./joobqui license:status` (prints `eligible`, `status`, `paid_until`); renew or re-enable it in the portal,
then `./joobqui license:refresh` (or wait up to 15 minutes for the next heartbeat). `402 sso_upgrade_required` means the
tier does not include single sign-on.

## The server opens the setup page, or will not start without a licence

**What you see.** The log says "JoobQ is not set up yet" and the server serves only the setup page; or, with
`JOOBQUI_SETUP=off`, it exits saying it is not connected to JoobQ or that the saved licence cannot be used.

**Why.** The server has no licence: it was never connected, its `/data` volume is new or was lost, or another server
was connected at the same address and replaced it.

**What to do.** Start it without `JOOBQUI_SETUP=off`, enter the setup code from the log, choose **Sign in with JoobQ**
and have an admin of your organization approve the code on the portal (or run `./joobqui connect --url https://...`).
Check that `/data` is a mounted volume that outlives the container.

## Connecting the server does not finish

**What you see.** The setup page (or `./joobqui connect`) says the code was denied, expired, or could not reach the portal;
or the server stopped with "Connecting with JOOBQUI_ENROLLMENT_TOKEN failed".

**What to do.**

- **Denied**: an admin chose Deny. Get a new code and approve it yourself. If nobody in your organization denied it,
  tell your admins.
- **Expired**: a code lasts 10 minutes. Choose **Get a new code**.
- **The portal could not be reached**: the server, not your browser, must reach app.joobq.io over HTTPS. Check its
  outbound network and proxy.
- **Your organization has connected as many servers as its licence allows**: disable an old server on the licensing page.
- **The enrollment token is not valid**: it expired, was revoked, was used up, or is limited to another address. Create a
  new one on the licensing page; check that `JOOBQUI_PUBLIC_URL` is the address the token allows.

## The setup code is lost, or the setup page asks for it again

**What you see.** You no longer have the setup code, the page says "That is not the setup code", or after a while the
setup page asks for the code again.

**Why.** The code lives only in the running process: every start prints a new one, and the old one stops working. A
right code lets this browser in for 30 minutes; after that, enter the code again.

**What to do.** Read the current code in the log (`docker compose ... logs app`, or `docker logs <container>`; look for
"JoobQ is not set up yet"). Restarting the server prints a new code. After 20 wrong tries in a minute the page asks you
to wait a minute.

## The server stops: "cannot be opened with this key" or "its key is missing"

**What you see.** The server exits at start with one of:

- `ERROR: /data/joobqui.conf exists but its key is missing (JOOBQUI_BOOTSTRAP_KEY or /data/joobqui.key)`
- `ERROR: /data/joobqui.conf cannot be opened with this key (wrong JOOBQUI_BOOTSTRAP_KEY or joobqui.key, or the file was changed)`
- `ERROR: /data/joobqui.conf cannot be opened with this key` (the file opened, but it was saved for something else)

**Why.** The settings file on the data volume is encrypted with a key kept beside it (`joobqui.key`) or given in
`JOOBQUI_BOOTSTRAP_KEY`. The key is missing, is another one, or the file was changed.

**What to do.**
1. If you set `JOOBQUI_BOOTSTRAP_KEY`, check it is the value the file was saved with. If you restored `/data` from a
   backup, restore `joobqui.key` with it (or the `JOOBQUI_BOOTSTRAP_KEY` you kept outside).
2. If neither can be found, the saved settings are lost. Move `joobqui.conf` out of the data directory (or empty the
   volume) and start the server: it opens the setup page; enter the connections and **Sign in with JoobQ** again (an
   admin of your organization approves the reconnect). The server generates new secrets: everyone has to sign in again,
   and the secrets saved before under the old keys cannot be read any more: notification-channel secrets, secret
   settings of the Settings page (such as the mail password and the SDK token: the server warns and ignores them; save
   them again) and two-factor secrets (an admin resets the two-factor authentication of those who used it). Jobs whose
   arguments were sealed with the old payload key cannot run. The rest of the data in PostgreSQL and Redis is kept.

## Reconnecting a server that is running

**What you see.** The **Licence** card on the **Settings** page says *not connected*, or the server lost its licence
(it was disabled on the licensing page, or replaced by another server at its address).

**What to do.** Choose **Reconnect** (**Connect** when it has none) on the Licence card: it shows a short code; an admin
of your organization approves it at app.joobq.io, and the server restarts by itself to use the new licence. From a
terminal: `./joobqui connect --reconnect`. See [Licence and Pro key](/operate/licence).

## Disconnect says the clock is off

**What you see.** **Disconnect** on the Licence card, or `./joobqui disconnect --yes`, fails with "This server's clock
is off by about … (ahead of / behind the portal's)", code `signature_clock_skew`. The licence is kept.

**Why.** The server signs the request with the time; the portal refuses a time too far from its own. The server tries
once more with the portal's time, and the portal still refused it.

**What to do.** Fix the host's clock (enable NTP, for example `timedatectl set-ntp true`) and disconnect again.
`--force` does not help here: it is for a portal that no longer knows the server.

## The licensing page says a licence is used by more instances than expected

More instances of one server checked in within the last hour than its tier expects, or they came from more than one
network. Replicas and blue/green deploys explain it; so does a copy of the server's `/data` volume running somewhere
else. If you do not recognise the instances, disable the server on the licensing page and connect it again: the copy
stops being licensed. If you need more instances, ask us to raise the limit.

## 503 sdk_token_not_configured, 401 sdk_token_required

The server has no SDK token (`503`), or the worker sends no token or a different one (`401`). Save one on the console's
**Settings → Security** page (**SDK gateway token**; it applies within seconds), or set `JOOBQUI_SDK_TOKEN` (or
`JOOBQUI_SDK_TOKEN_FILE`) on the server, and give the worker the same value, without a trailing newline. A token shorter
than 32 characters is refused by the console and, set in the environment, stops a production server.

## 422 on a blueprint (the worker logs a refused blueprint)

The gateway refused the blueprint and the worker does not send it again: a reference to an unknown or a later step, a
duplicate node name, a query named `state` or `steps`, an
`after:` naming an unknown step or making a cycle. `409` means a Crystal workflow already uses the name. Fix the
definition and restart the worker. (A `5xx` or network error is retried with the worker's registration.)

## A job or step failed with LeaseExpired

The worker holding it stopped renewing its lease: it was killed, it lost the network, or the process was blocked for longer
than the lease (`lease_ttl_ms`, 30 s by default). The task was queued again with one retry used; a job with none left went
to the dead letter queue. A workflow step runs again after a crash only if it declares retries.

## A step timed out although its worker is alive

The step has `heartbeat_ms` and its handler did not call `ctx.heartbeat()` within it (the worker's own lease renewals do
not count), or the worker runs an SDK release that does not beat. Call `ctx.heartbeat()` more often than `heartbeat_ms`,
or raise it. `timeout_ms` limits one attempt (24 h by default) and `schedule_to_start_ms` the wait for a worker.

## A run ended timed_out

The blueprint's `timeout_ms` (the whole run's deadline) passed. It is off by default.

## Jobs are not picked up

- No worker serves that queue or job type: compare the job's `queue` and `job_type` with what the worker registers (the
  **Workers** page lists each worker's queues).
- The queue is paused, or its concurrency limit is reached (**Queues** page).
- The queue has a throttle: at most one claim per `period / limit`.
- The worker cannot reach the server: from its host,
  `curl -sS "$JOOBQ_GATEWAY_URL/api/v1/sdk/openapi.json" -o /dev/null -w '%{http_code}\n'` must print `200`. SDK workers
  retry quietly (250 ms, doubling up to 5 s).
- A delayed job (`delay_ms`, `run_at_ms`) waits for its time.

## Schedules do not fire

- **Job schedules** are fired by the schedule runner of the web process and of any `--worker` process; a paused schedule
  skips its ticks, which are not made up on resume. A YAML entry that cannot run (bad pattern, zone or class) is listed with
  its problem.
- **Workflow schedules** fire only while a process runs the engine's scheduler: a joobq-pro workflow `Worker`, or the web
  process with `JOOBQUI_WORKFLOW_SCHEDULER=true`. `GET /api/v1/workflow-scheduler` says whether one is alive.

## SDK steps reach Crystal workers (mixed engine versions)

A process on the same Redis conducts workflows with joobq-pro older than 0.4.1, which ignores a blueprint's task queue.
Upgrade every process that conducts workflows to joobq-pro 0.4.1 or later.

## The dead letter queue keeps growing

Look at the error class and frames on the dead-letter page: a non-retryable error, an exhausted retry policy, or
`LeaseExpired` (workers dying). Re-drive after the fix (`POST /api/v1/dlq/redrive`), and set
`JOOBQUI_DLQ_RETENTION_DAYS` if old entries should go.

## Throughput is low

Run more worker processes first (each runs `concurrency` tasks), then more server instances. `bench/BASELINE.md` in the
repository has measured numbers for the gateway and for Crystal workers.
