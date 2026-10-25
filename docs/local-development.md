# Local development

How to run JoobQUI on your machine and see every feature working. [`README.md`](../README.md) has the full reference, [`OPERATIONS.md`](../OPERATIONS.md) the runbook.

## Quick start

You need PostgreSQL and Redis running, Crystal (`.tool-versions`), and for the console Node and pnpm; see "Prerequisites" in the README.

```bash
script/dev
```

It starts three processes, prefixes each line of output with its name, and stops them all on Ctrl-C:

| Process | What it does |
|---|---|
| `web` | `bin/joobqui`: the API, the live stream and the built console under `/ui/`. Applies the migrations, so it starts first |
| `demo` | `bin/joobqui-demo-worker`: runs the workflows `smoke-test`, `order-fulfilment` and `ledger-close` |
| `queue` | `bin/joobqui --worker`: processes the JoobQ queues and fires the schedules |

It builds `bin/` when it is missing (`script/dev --build` forces it), creates the database named in `DATABASE_URL` when it does not exist, and checks that Redis answers. The console is not built for you; if `frontend/.output/public` is missing it says so and prints the command.

Open <http://localhost:8080/>. Sign-up is closed by default, so the first account comes from the command line. `script/dev` runs any `task:name` with the same environment as the server:

```bash
script/dev accounts:create you@example.com yourname
```

The first account is an admin; later ones are operators unless you pass `--role viewer|operator|admin`. Sign in as each role to see what the console disables. The other tasks are in the README ("Command-line tasks").

### What `script/dev` sets

Anything you export beforehand wins (`DATABASE_URL=postgres://localhost/mydb script/dev`). `REDIS_*`, `SMTP_*` and `JOOBQUI_*` variables pass through untouched.

| Variable | Default |
|---|---|
| `DATABASE_URL` | `postgres://localhost:5432/joobqui_dev` |
| `SESSION_SECRET` | a fixed development value, so a restart does not sign you out |
| `HOST`, `PORT` | `127.0.0.1`, `8080` |
| `CRYSTAL_ENV` | `development` |
| `JOOBQUI_UI_DIR` | `frontend/.output/public` |
| `JOOBQ_CONFIG_FILE` | `config/joobq.local.yml` |

An exported but empty `REDIS_PASS` is unset first: JoobQ would send `AUTH ""` and a Redis without a password refuses it (`ERR AUTH <password> called without any password configured`). If your Redis has a password, export `REDIS_PASS` as usual.

### The local JoobQ config

JoobQ reads `config/joobq.production.yml` only when `CRYSTAL_ENV=production`; in development it needs `JOOBQ_CONFIG_FILE`. On the first run `script/dev` writes `config/joobq.local.yml` (not tracked by git, edit it freely): the production file plus a `schedulers:` section with two schedules.

- a `TestJob` every 5 seconds: fills the `test` queue and the throughput charts;
- a `FailJob` every 15 seconds: lands in the dead letters, to re-drive or purge.

Nothing in the console or the API enqueues an ordinary job (the Jobs page retries and deletes), so schedules are how the queues get traffic. All three processes must read the same file: the web process lists the schedules, the queue worker fires them.

## Features, one by one

| Feature | Try it |
|---|---|
| Overview, queues, jobs, dead letters | Already busy with the two schedules above. Pause and resume a queue, re-drive or purge dead letters |
| JoobQ schedules | Schedules page: next runs, last run, run now, pause. Add entries to `config/joobq.local.yml` (cron or interval; the README's "Schedules" section has the syntax) |
| Workflows | The Workflows page has two tabs. **Registered** (the one it opens on) lists the workflows that `web` and the `demo` worker published (allow up to 15 seconds after they start), each with a Start button, in a box of fixed height with a filter and "Load more" so that thousands stay usable. **Runs** is the table of runs, empty until you start one; a link with a status filter, or `?tab=runs`, opens it. Press Start, leave Input as `{}` (all three run with it), or `POST /api/v1/workflows`. `smoke-test`: two quick steps around a timer. `order-fulfilment`: stops at `manager_approval` until you signal `approve`; input `{"order":"A1","amount":100,"fault":"charge"}` shows a retry, `"fault":"pack"` shows the earlier steps undone. `ledger-close`: outlasts its 2 second limit and ends `timed_out`. A name is listed and startable once its worker has registered it, so `demo` must have been started (a name stays listed after its worker stops, because the definition stays in Redis; a run needs a running worker to make progress) |
| Metrics | `curl -H "Authorization: Bearer $TOKEN" http://localhost:8080/metrics` |
| API tokens | Access page (admin), or for scripts `JOOBQUI_API_TOKENS=$(printf '%s' dev-token \| shasum -a 256 \| cut -d' ' -f1):operator` before `script/dev`, then `Authorization: Bearer dev-token` |
| Webhook alert channels | Export `JOOBQUI_ALLOW_PRIVATE_WEBHOOKS=true` (channels must otherwise be https and public), sign in as admin, add a webhook channel pointing at a local receiver on the Alerts page, press Test. The delivery is JSON with `X-JoobQUI-Delivery`, signed when the channel has a secret |
| Alert rules | Alerts page; rules are checked every 30 seconds |
| Sign-up modes | `JOOBQUI_SIGNUP=invite script/dev`, then `script/dev invites:create`; or `JOOBQUI_SIGNUP=open` |
| Two-factor | Security page (QR code for an authenticator app). `JOOBQUI_MFA_REQUIRED_ROLES=admin` makes admins enrol; `script/dev accounts:mfa:reset EMAIL` undoes it |
| Audit log, data governance | Audit and Access pages (admin); everything you did above is in the log |
| Workflow search attributes and schedules | `JOOBQUI_WORKFLOW_ATTRIBUTES=customer:keyword,total:int` and `JOOBQUI_WORKFLOW_SCHEDULER=true` |
| Sealed job fields | `JOOBQUI_PAYLOAD_KEYS=id:$(openssl rand -base64 32)` for all three processes, uncomment `sealed_email` in the local config and schedule `SealedEmailJob`; the console shows `[encrypted]`. See `jobs/sealed_email_job.cr` |
| Retention | `JOOBQUI_DLQ_RETENTION_DAYS`, `JOOBQUI_WORKFLOW_RETENTION_DAYS` (workflow deletion cannot be undone: use a throwaway Redis) |
| Single sign-on | Needs an OpenID Connect provider (the repo ships none; Dex or Keycloak in Docker). `JOOBQUI_PUBLIC_URL=http://localhost:8080`, `JOOBQUI_OIDC_ALLOW_PRIVATE_HOSTS=true` for an http provider; README "Single sign-on" |
| Mail (password reset, confirmation, email alerts) | Needs `SMTP_HOST`, `SMTP_USERNAME` and `JOOBQUI_PUBLIC_URL`. The client speaks STARTTLS only and checks the certificate, so a local mail catcher with a self-signed certificate is likely to be refused; a provider's sandbox SMTP is the safer choice. Without SMTP, reset requests are accepted and logged as not sent |

## Faster loops

- **Console only, no backend:** `cd frontend && pnpm install && pnpm dev` at <http://localhost:3000>, on a built-in synthetic backend. `?role=viewer` shows the console as a viewer, `?without=workflow_updates` hides a capability, `?scheduler=down` shows the schedules warning, `?definitions=2000` adds made-up registered workflows to try the list at scale.
- **Console with hot reload on the real server:** start `script/dev`, then `cd frontend && NUXT_PUBLIC_MOCK_MODE=false pnpm dev`. Nitro proxies `/api/v1` to `http://localhost:8080` (`NUXT_JOOBQ_UPSTREAM` changes it).
- **Server changes:** Ctrl-C, `script/dev --build`.

## Tests

- `script/e2e` builds the stack and drives a real browser through sign-in, workflows, queues and dead letters, on its own Redis (port 6390) and database. It refuses to touch a non-empty Redis. See [`frontend/docs/e2e.md`](../frontend/docs/e2e.md).
- `crystal spec` **flushes the Redis it uses**. Run it only against a throwaway one, as in the README ("Running Tests"); never against the Redis `script/dev` uses.
- Console: `cd frontend && pnpm typecheck && pnpm test`.
