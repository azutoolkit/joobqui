# End-to-end tests against the real stack

`frontend/e2e/live-stack.spec.ts` drives the built console in a real browser against the real `joobqui-selfhosted`
server, Redis, Postgres and a workflow worker. Nothing is faked: the browser signs in with a local account, the tests
call the API with a real bearer token, and the jobs run on the real engine. It catches session cookies, the WebSocket
handshake, wire formats, and the engine's real event stream. (The mock-mode suites in `frontend/e2e/` need none of
this.)

```bash
script/e2e                    # everything
script/e2e -g "terminate"     # extra arguments go to `playwright test`
```

## What it needs

| Needs | Why |
|---|---|
| `crystal` 1.22.2+, `shards`, `node` 20.19+ (or 22.12+), `pnpm`, `psql`, `redis-cli`, `curl`, `sha256sum` (or `shasum`) | build the server and the console, hash the API token; the script checks for them |
| `redis-server` (or a Redis already on `E2E_REDIS_PORT`) | queues, workflow histories, the event stream, signed-out sessions |
| a reachable Postgres (`DATABASE_URL`) | accounts, the audit log, saved settings; the disposable database is created if missing |
| a Chromium for Playwright (`pnpm exec playwright install chromium`, or `PLAYWRIGHT_CHROMIUM=/path/to/chromium`) | the browser |

Postgres is not started for you. One line with Docker:
`docker run -d -p 5432:5432 -e POSTGRES_HOST_AUTH_METHOD=trust postgres:16`.

## What the script does

1. Starts Redis on `E2E_REDIS_PORT` (default 6390) unless one answers there. It refuses to run against a Redis that
   is not empty (set `E2E_FLUSH=1` to empty it): the run needs a clean slate, and must never empty a real one.
2. Creates the database of `DATABASE_URL` if it does not exist.
3. Builds `bin/joobqui-selfhosted` (`shards build`, no build flags) and generates the console with
   `NUXT_APP_BASE_URL=/ui/ NUXT_PUBLIC_MOCK_MODE=false` (live driver, served same-origin under `/ui/`).
4. Creates the local admin account with
   `JOOBQUI_ACCOUNT_PASSWORD=$E2E_PASSWORD joobqui-selfhosted accounts:create $E2E_USER e2e_admin --role admin`, which
   applies the migrations first. An account left by an earlier run is kept; its password must still be `E2E_PASSWORD`.
5. Starts the server and `joobqui-selfhosted --demo-worker` (the demo workflow worker), then waits for
   `/api/v1/capabilities`. The server gets `JOOBQUI_API_TOKENS=<SHA-256 of E2E_TOKEN>:admin`, so `E2E_TOKEN` is an
   admin bearer token, and `JOOBQUI_SIGNUP=closed`. `JOOBQUI_DATA_DIR` is an empty temporary directory, so no
   bootstrap file is read.
6. Waits until the worker has registered its `wf_activities` queue, then runs Playwright, one worker at a time
   (the tests share one Redis and one engine, so they run in order).
7. Stops what it started and, on failure, prints the tail of each log. Process exits are detected at once instead of
   being hidden behind a readiness timeout.

Two-factor authentication: a role has to enrol a second factor only when `JOOBQUI_MFA_REQUIRED_ROLES` names it, and
the script unsets that variable. The admin account gets a full session at its first sign-in, and the tests need no
authenticator app. Settings saved in the console fill what the environment leaves unset, so use a database that only
these runs use.

| Variable | Default |
|---|---|
| `E2E_REDIS_PORT` | `6390` |
| `E2E_PORT` | `4000` |
| `DATABASE_URL` | `postgres://postgres@localhost:5432/joobqui_e2e` |
| `E2E_USER` / `E2E_PASSWORD` | `e2e@example.com` / `Passw0rd!e2e` (the local admin account the browser signs in with) |
| `E2E_TOKEN` | `e2e-token` (the bearer token the tests use for direct API calls) |
| `E2E_FLUSH` | unset |

## What is covered

Local sign-in (a wrong password is refused; the right one gives an HttpOnly session cookie and a live WebSocket), the
redirect for signed-out visitors, the old front doors (`/` sends a stranger to `/ui/login`, which shows no "Sign in
with ..." and no sign-up link; `/accounts/new` leads to `/ui/signup`, which says sign-up is closed and shows no form),
the overview with the real worker, and then, from the console, against the real engine:

- the throughput series fills from the jobs the workers really process (the sampler reads JoobQ's counters);
- the run times of those jobs become latency percentiles in milliseconds, overall, per queue and in the live tick;
- a `smoke-test` run started from the "Start workflow" dialog finishes, and the console agrees with `GET /api/v1/workflows/:id`;
- `order-fulfilment`: a payment failure is retried, a signal approves, the run completes;
- a failing run undoes its earlier steps (compensations in reverse order) and can be re-driven (one re-drive per run, id `<id>-redrive`);
- a 100 KB signal payload is announced trimmed on the event stream, stored whole, and shown whole on the open page;
- `ledger-close` (a demo run that outlasts its 2 s limit): the console says "timing out" (not "cancelling") until the run ends `timed_out`;
- terminating a run that waits for a signal;
- pausing and resuming a queue from the console, checked in Redis (`joobq:v1:paused:<name>`);
- bulk re-drive of dead-lettered jobs puts each back on its queue exactly once;
- a page left open is sent to sign-in when its session is signed out elsewhere (the server closes its live connection);
- signing out ends the session, and a copied cookie stops working.

## Running it by hand

`script/e2e` is a thin wrapper. To debug, start the pieces yourself with the same environment: `DATABASE_URL`,
`SESSION_SECRET`, `REDIS_HOST`, `REDIS_PORT`, `JOOBQ_ENV=test`, `CRYSTAL_ENV=development`,
`JOOBQUI_UI_DIR=frontend/.output/public`, `JOOBQUI_DATA_DIR` (an empty directory), `JOOBQUI_SIGNUP=closed`,
`JOOBQUI_API_TOKENS` (the SHA-256 hash of your token, then `:admin`), and `PORT` (the port you will pass as
`E2E_BASE_URL`). Create the account once with
`JOOBQUI_ACCOUNT_PASSWORD=... bin/joobqui-selfhosted accounts:create e2e@example.com e2e_admin --role admin`, run
`bin/joobqui-selfhosted` and `bin/joobqui-selfhosted --demo-worker`, and then:

```bash
cd frontend
E2E_STACK=1 E2E_BASE_URL=http://localhost:4000 E2E_USER=... E2E_PASSWORD=... E2E_TOKEN=... E2E_REDIS_PORT=6390 \
  pnpm exec playwright test e2e/live-stack.spec.ts --workers=1 --headed
```

## In CI

`.github/workflows/ci.yml` runs this as the "real stack" job, next to the Crystal specs, the console checks and a
Docker build, with a PostgreSQL 16 service and the Redis the script starts. The script needs no repository secret:
every shard is public (JoobQ Pro is part of `joobq`), and the script makes the account and the token itself.

## Gotchas

- **Do not run `crystal spec` against the Redis the stack uses.** The demo worker consumes `wf_activities`, so the
  engine specs of JoobQ Pro would see their jobs taken and fail. Give the specs another `REDIS_PORT`, or stop the stack.
- The session cookie is `Secure`; Chromium accepts that on `http://localhost`, other browsers or hosts need TLS.
- Wrong passwords count against the sign-in throttle (5 for one account from one client in 5 minutes). The suite
  makes two; running only the sign-in test several times in a row can lock the account for a few minutes.
- A run is a few minutes the first time (Crystal compile, `nuxt generate`) and about two minutes after that; the
  tests themselves take a little over one.

## Not covered

Redis Cluster, more than one orchestrator process, load, a Redis restart mid-run, sign-in with a second factor, and
single sign-on through an identity provider (`spec/api/mfa_spec.cr` and `spec/api/sso_spec.cr` cover those two).
