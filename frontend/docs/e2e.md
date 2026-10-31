# End-to-end tests against the real stack

`frontend/e2e/live-stack.spec.ts` drives the built console in a real browser against a real joobqui, Redis,
Postgres and workflow worker. The remote SaaS identity provider is an explicit test double;
licensed authorization, engine APIs and storage are real. It catches session cookies,
the WebSocket handshake, wire formats, and the engine's real event stream. (The mock-mode suites in
`frontend/e2e/` need none of this.)

```bash
script/e2e                    # everything
script/e2e -g "terminate"     # extra arguments go to `playwright test`
```

## What it needs

| Needs | Why |
|---|---|
| `crystal` 1.22+, `shards`, `node` 20.19+ (or 22.12+), `pnpm`, `psql`, `redis-cli` | build joobqui, the demo worker and the console; the script checks for them |
| `redis-server` (or a Redis already on `E2E_REDIS_PORT`) | queues, workflow histories, the event stream |
| a reachable Postgres (`DATABASE_URL`) | application persistence; the disposable database is created if missing |
| a Chromium for Playwright (`pnpm exec playwright install chromium`, or `PLAYWRIGHT_CHROMIUM=/path/to/chromium`) | the browser |

Postgres is not started for you. One line with Docker:
`docker run -d -p 5432:5432 -e POSTGRES_HOST_AUTH_METHOD=trust postgres:16`.

## What the script does

1. Starts Redis on `E2E_REDIS_PORT` (default 6390) unless one answers there. It refuses to run against a Redis that
   is not empty (set `E2E_FLUSH=1` to empty it): the run needs a clean slate, and must never empty a real one.
2. Builds the locked shard targets plus `bin/joobqui-e2e` from the guarded
   `spec/support/licensed_stack_app.cr` entrypoint (`-De2e_fixture`), and generates the console with
   `NUXT_APP_BASE_URL=/ui/ NUXT_PUBLIC_MOCK_MODE=false` (live driver, served same-origin under `/ui/`).
3. Starts the test-only licensed server and worker, then waits for `/api/v1/capabilities`.
   `E2E_USER` / `E2E_PASSWORD` authenticate only at the fixture provider completion endpoint.
   The fixture issues revocable HttpOnly browser sessions and an admin identity; no local account is seeded.
   The server uses the real `LicensedGate` and `LicensedAuthenticator`.
4. Waits until the worker has registered its `wf_activities` queue, then runs Playwright, one worker at a time
   (the tests share one Redis and one engine, so they run in order).
5. Stops what it started and, on failure, prints the tail of each log. Process exits
   are detected immediately instead of being hidden behind a readiness timeout.

| Variable | Default |
|---|---|
| `E2E_REDIS_PORT` | `6390` |
| `E2E_PORT` | `4000` |
| `DATABASE_URL` | `postgres://postgres@localhost:5432/joobqui_e2e` |
| `E2E_USER` / `E2E_PASSWORD` | `e2e@example.com` / `Passw0rd!e2e` |
| `E2E_TOKEN` | `e2e-token` (the bearer token the tests use for direct API calls) |
| `E2E_FLUSH` | unset |

## What is covered

Shared-login completion (invalid provider credentials refused, local password login closed,
HttpOnly session cookie, live WebSocket), the redirect for signed-out visitors,
the old front doors (`/` sends a stranger to `/ui/login`, `/accounts/new` also returns to shared sign-in instead of offering local sign-up),
the overview with the real worker, and then, from the console, against the real engine:

- the throughput series fills from the jobs the workers really process (the sampler reads JoobQ's counters);
- a `smoke-test` run started from the "Start workflow" dialog finishes, and the console agrees with `GET /api/v1/workflows/:id`;
- `order-fulfilment`: a payment failure is retried, a signal approves, the run completes;
- a failing run undoes its earlier steps (compensations in reverse order) and can be re-driven (one re-drive per run, id `<id>-redrive`);
- `ledger-close` (a demo run that outlasts its 2 s limit): the console says "timing out" (not "cancelling") until the run ends `timed_out`;
- terminating a run that waits for a signal;
- pausing and resuming a queue from the console, checked in Redis (`joobq:queue:<name>:paused`);
- bulk re-drive of dead-lettered jobs puts each back on its queue exactly once;
- a page left open is sent to sign-in when its session is signed out elsewhere (the server closes its live connection);
- signing out ends the session, and a copied cookie stops working.

## Running it by hand

`script/e2e` is a thin wrapper; to debug, start the pieces yourself with the same environment
(`DATABASE_URL`, `SESSION_SECRET`, `REDIS_HOST`, `REDIS_PORT`, `JOOBQ_ENV=test`,
`E2E_USER`, `E2E_PASSWORD`, `E2E_TOKEN`, `JOOBQUI_UI_DIR` = `frontend/.output/public`,
`PORT` = the port you will pass as `E2E_BASE_URL`), run `bin/joobqui-e2e` and
`bin/joobqui-demo-worker`, and then:

```bash
cd frontend
E2E_STACK=1 E2E_BASE_URL=http://localhost:4000 E2E_USER=... E2E_PASSWORD=... E2E_TOKEN=... E2E_REDIS_PORT=6390 \
  pnpm exec playwright test e2e/live-stack.spec.ts --workers=1 --headed
```

## In CI

`.github/workflows/ci.yml` runs this as the "real stack" job, next to the Crystal specs, the console checks and a
Docker build. Three of its jobs need to read the private `azutoolkit/joobq-pro` repository, so the repository needs a
secret **`JOOBQ_PRO_TOKEN`** (a fine-grained token with *Contents: read* on that repository). Without it those jobs are
**skipped** (not failed) and the run carries a warning saying so, so a green run without the secret has not run the
Crystal specs, the real stack or the image build. Pull requests from forks and Dependabot do not receive secrets.

## Gotchas

- **Do not run `crystal spec` against the Redis the stack uses.** The demo worker consumes `wf_activities`, so the
  engine specs in joobq-pro would see their jobs taken and fail. Give the specs another `REDIS_PORT`, or stop the stack.
- The session cookie is `Secure`; Chromium accepts that on `http://localhost`, other browsers or hosts need TLS.
- A run is a few minutes the first time (Crystal compile, `nuxt generate`) and about 40 s after that.

## Not covered

Redis Cluster, more than one orchestrator process, load, a Redis restart mid-run, and anything that needs a
production license key.

## Licensing boundary

The provider-completion endpoint exists only in the test entrypoint under `spec/`.
It cannot compile without `-De2e_fixture`, is not a shard target, and is absent
from both production Docker images. Its loopback HTTP cookie is solely a browser
fixture. Production still requires SaaS settings, signed paid assertions and Secure
cookies; this harness adds no production environment switch or login bypass.

PKCE, signed proofs, paid entitlement, membership changes and issuer failures are
covered by `spec/licensed_selfhost_spec.cr`, `spec/control_plane/licensing_spec.cr`
and the licensed deployment smoke test. This engine/browser suite does not claim
to verify a real SaaS provider or Stripe checkout.

CI startup regression verification: the guarded licensed harness compiled with
Crystal 1.22.2, refused compilation without its fixture flag, the self-hosted
production frontend generated successfully, and all 17 real-stack browser
scenarios passed against real Redis, PostgreSQL and the workflow worker.
