# Portal load test: licence check-in and Stripe webhook (#77)

`bench/portal-load.py` drives the two paths that a portal restart or a busy day loads. It is standard-library Python and
creates nothing on the target. **Status: the script is checked against a stub server (`portal-load.py selftest`); no
number below has been measured on the portal yet.** The runs in section 3 need a staging portal, which this repository
cannot provide.

## 1. What it sends

| Command | Request | Notes |
|---|---|---|
| `heartbeat` | `POST /v1/licensing/heartbeat`, Basic auth `deploymentUuid:secret`, JSON `origin`, `active_users`, `version`, `instance_id`, `worker_count` | One credential is paced to `--per-minute` (default 4), under the portal's limit of 60 per minute per deployment and client address. N credentials give about N x 4 / 60 requests per second. A restart storm is many deployments, not one fast one |
| `webhook` | `POST /billing/stripe/webhook`, `Stripe-Signature: t=<now>,v1=HMAC-SHA256(secret, "t.body")`, a fresh `evt_` id per request | Use a Stripe **test** signing secret on a staging portal. Events must be signed within 300 s and be at most 64 KiB; a replayed id is a no-op, so every request carries a new one. Pick `--event-type` of a kind the portal ignores or can resolve without calling Stripe (the default `customer.created` is unverified: check the portal's webhook handler first, or a real Stripe test API call per event will skew the numbers) |

Heartbeat credentials come from enrolling real servers against the staging portal (enrollment tokens, one per deployment;
`max_deployments` of the staging organization must allow them): put each deployment's uuid, secret and origin in
`creds.json`. Do not run against production.

## 2. Limits a run must respect

- Heartbeat: 60 per minute per deployment and address (PostgreSQL buckets, shared by replicas). Enrollment: 10 failures per
  5 minutes per address and 1200 per minute overall; device authorize 600 per minute. Do not load-test those with real tokens.
- Behind a proxy set `JOOBQUI_CLIENT_IP_HEADER`, or every caller counts as one client and the buckets fill at once.
- A single portal worker (`CRYSTAL_WORKERS=1`, plan `starter`) is CPU-bound on the Ed25519 token signing of a heartbeat that
  carries an installation key.

## 3. The runs (to do on staging, sized like production)

```sh
python3 bench/portal-load.py heartbeat --base https://STAGING --credentials creds.json --workers 32 --seconds 120
python3 bench/portal-load.py webhook   --base https://STAGING --secret whsec_TEST --workers 8 --seconds 60
```

Record for each run: requests per second, p50/p95/p99, error and 429 counts, database connections in use and CPU, then
write the result into a table in this file, with the date, the commit and the Render plan. State the number of
deployments one instance supports, with headroom, from the heartbeat run.

## 4. Findings from reading the code (no run)

- Two replicas are safe for check-ins and webhooks: rate limits, sessions and revocations are in PostgreSQL; webhook
  idempotency is an advisory lock plus the unique event id; billing updates use `FOR UPDATE`; the maintenance sweep is elected
  with an advisory lock. Per-process state that is **not** shared: the 30-second `AccountStanding` and `MfaGate` caches, so a
  role change or deactivation reaches another replica up to 30 s late (OPERATIONS.md). The heartbeat path uses neither.
- `pro_usage_reports` gets a row per heartbeat that carries an `instance_id` (about 96 a day per deployment at a 15 minute
  check-in); `Maintenance#sweep` deletes rows older than 90 days, 500 per sweep (#127), which keeps up with about 7,500
  deployments at that rate. The Privacy Policy's retention text matches it.
- The pool: `JOOBQUI_DB_POOL_SIZE=10` on the `starter` plan with one worker; raise it only together with the database plan's
  connection limit.
