# Changelog

Releases of JoobQUI (the self-hosted server and the nine SDKs, which share one version). Newest first. The documentation links to this file from [Changelog](https://azutoolkit.org/docs/joobqui/operate/changelog).
Before 0.7.2 there were no tagged releases: see the Git history.

Only the latest release is supported, and fixes (security fixes too) ship in new releases only: see
[Supported versions](https://azutoolkit.org/docs/joobqui/operate/upgrading#supported-versions).

## Unreleased

### Added

- Edit mode in the development dashboard of a running server: with `REMOTE_DASHBOARD_EDIT=tasks`, `azu connect --edit` can run `retention:run` (the dead-letter retention, now). Each run is signed with an SSH key and is in the audit log before it starts. Off by default.
- The development dashboard (requests, SQL, errors) of a running server, for people you list, through SSH: `REMOTE_DASHBOARD_PEOPLE` opens it on `127.0.0.1:7070` of the server, and `azu connect` shows it in the browser, read-only and for a time. Off by default. Each visit is in the audit log (`dashboard.open`, `dashboard.close`) before anything is shown. See [Look at production](https://azutoolkit.org/docs/joobqui/operate/look-at-production).
- The image lets in a host's own SSH server, as Render has: its account has a shell, no password that works, and `/app/.ssh`. The image has no SSH server.

### Fixed

- A `joobqui-selfhosted --worker` process shows on the console's Workers page, and follows the concurrency set for a queue there. It never registered itself, so the page said "No workers connected" while it ran jobs. An application's own Crystal worker does the same by calling `JoobQ::WorkerRegistry.new.start` before `JoobQ.forge` (the release of `joobq` after 0.9.0 does it in `forge`).
- The refusal of a join token behind a proxy that ends TLS (`403 https_required`) names the setting that is missing, `JOOBQUI_CLIENT_IP_HEADER`, on the server and in the worker's log.

### Changed

- The documentation moved to https://azutoolkit.org/docs/joobqui/ (the azu documentation portal). Its source is plain Markdown in `docs/`, listed in `docs/SUMMARY.md`; the console's Documentation link, `GET /documentation`, the welcome mail and the SDK READMEs point there.
- Error links moved: `docs_url` in an API error, the address a coded SDK message ends with, and the `url` of the API and SDK entries of `errors/codes.json` are now `https://azutoolkit.org/docs/joobqui/reference/error-codes#JQ-xxx`, one page that lists every code (`docs/reference/error-codes.md`, generated from the registry). JoobQ's and JoobQ Pro's own messages follow with `joobq` 0.9.1 (next entry); the server strips and recognises both forms.
- JoobQ is pinned to 0.9.1. The JoobQ and JoobQ Pro entries of `errors/codes.json`, and the address their coded messages end with, are now `https://azutoolkit.org/docs/joobqui/reference/error-codes#JQ-xxx` too; a message stored by an older worker (a dead letter, a workflow's history) keeps the `https://joobq.io/errors/JQ-xxx` it was written with, and the API still strips either form.
- Azu is pinned to 1.46.0 and CQL to 1.4.2. A JSON body that is not valid UTF-8 is refused with `400` before anything reads it; a sign-in with such a name was recorded in the audit log as a failed one and no longer is. A NUL character (`\u0000`) in a job's arguments, a worker's output or a stack trace is accepted as before.
- The welcome mail has no Terms or Privacy links, and questions go to support@joobq.io.

### Removed

- The joobq.io website (`website/`, its Render Blueprint `render.yaml`, its workflows) and its legal pages; `SECURITY.md` no longer refers to them or to a `security.txt`.
- The price catalog (`catalog/`, `script/catalog.mjs`) and the break-even simulator (`tools/breakeven-simulator/`), left from the paid plans.
- The GitBook copy of the documentation (`.gitbook.yaml`, `docs/tutorials`, `docs/how-to`, `docs/reference`, `docs/explanation`) and the VitePress site `docs/site`: its pages are now the plain Markdown of `docs/`, and its generator and gates are in `script/docs/`.
- Planning notes of the portal era (`docs/PLAN.md`, `docs/plans/`, `docs/previews/`, `docs/enterprise-ui-review.md`, `docs/release-readiness.md`).

### Fixed

- A server configured by its environment (`DATABASE_URL` and Redis set, so no setup page) and started without `SESSION_SECRET` stopped with an unhandled `Missing ENV key: "SESSION_SECRET"`. It now generates the secrets the setup page would (`SESSION_SECRET`, `JOOBQUI_SECRETS_KEY`, `JOOBQUI_PAYLOAD_KEYS`, each only when unset), keeps them encrypted in `JOOBQUI_DATA_DIR` and says so in its log; without a writable data directory it stops with a line that says what to set. Several instances that do not share the directory must be given the same `SESSION_SECRET`.
- A command-line task without a session secret stops with a line that says what to do, instead of a stack trace.

### Changed

- PostgreSQL is required by the web process: a server started with only a Redis address (`REDIS_URL`, `REDIS_HOST`) used to start without accounts, so nobody could sign in, and `/readyz` stayed `503`. It now shows the setup page, with the Redis address as set by the environment, and asks for PostgreSQL. With `JOOBQUI_SETUP=off` and no `DATABASE_URL`, the web process, `migrate` and the account tasks (`accounts:*`, `invites:create`) stop with `DATABASE_URL is not set: ...` instead of failing later. A `--worker`, `--demo-worker`, `doctor`, `keyspace:migrate` and the `sdk:*` tasks still need only Redis.

### Removed

- The licence portal (`joobqui-control-plane`, app.joobq.io) is no longer part of JoobQUI: its code, console, image, deploy files, runbooks, specs and CI are gone from the repository. `shards build` makes one binary, `joobqui-selfhosted`.
- Licensing in the self-hosted server. The server needs no licence and makes no outbound call to JoobQ. Gone: the licence gate and its `402 paid_license_required`, **Sign in with JoobQ** (`/api/v1/saas/*`), the licence check-ins and their offline grace, the trial, the Licence card of the Settings page with its `/api/v1/settings/licence*` routes, `GET /api/v1/license`, and the setup routes `POST /api/v1/setup/connect` and `POST /api/v1/setup/trial`. The live stream is no longer closed when a licence ends.
- Tier limits. Single sign-on (`402 sso_upgrade_required`), audit streaming to a SIEM (`403 enterprise_required`) and the number of accounts (`license_user_limit_reached`) no longer depend on a plan: every server has all three, without limit.
- The `joobqui-selfhosted` commands `connect`, `disconnect`, `setup:import-license`, `license:status` and `license:refresh`.
- The build flag `-Ddev_bypass`.
- The environment variables `JOOBQUI_ENROLLMENT_TOKEN` (`_FILE`), `JOOBQUI_PORTAL_URL`, `JOOBQUI_DEPLOYMENT_NAME`, `JOOBQUI_LICENSE_DEV_BYPASS`, `JOOBQUI_LICENSE_PUBLIC_KEYS` (`_FILE`), `JOOBQ_PRO_PUBLIC_KEYS` and `JOOBQ_PRO_LICENSE` (`_FILE`). At start the server prints one warning for each of them that is set, and carries on.
- The `licence` and `pro` fields of the worker-join bundle.

### Changed

- JoobQUI is MIT licensed (`LICENSE`). JoobQ, JoobQ Pro, JoobQUI and the SDKs are free.
- `joobqui-selfhosted version` no longer prints `licensing` or `license_keys`, and `doctor` reports no licence.
- The SDK gateway's token check (`JOOBQUI_SDK_TOKEN`, `JOOBQUI_SDK_MIN_VERSION`) moved to a handler of its own, `src/handlers/sdk_gate.cr`. Its answers (`sdk_token_not_configured`, `sdk_token_required`, `sdk_too_old`) are unchanged.
- Error codes that are no longer raised stay in the registry (`errors/codes.json`), marked retired in 0.9.0.
- `GET /api/v1/capabilities` reports `siem_streaming: true` on every server.
- The setup page asks for the public address, Redis and PostgreSQL only. `JOOBQUI_PUBLIC_URL` is an ordinary setting and is no longer locked.
- Upgrading from a licensed server: upgrade the web process and its `--worker` processes together, and make sure an admin can sign in with a local account or your own single sign-on before you upgrade. `joobqui:license:*` keys in Redis and the licence fields of the bootstrap file are harmless leftovers. See "Upgrading to JoobQ 0.9" in `OPERATIONS.md`.

- JoobQ 0.9.0: JoobQ Pro (durable workflows, batches, unique jobs, rate limits across processes, metrics and alert rules) is part of the open-source `joobq` shard (MIT, `require "joobq/pro"`). The server no longer depends on the `joobq_pro` shard, and JoobQ Pro checks no licence key. The `JoobQPro::*` names, the `joobq_pro:` Redis keys and the JQ-7xx codes are unchanged; JQ-601 to JQ-605 are retired.
- Workflows, batches, rate limits, unique-job modes, latency percentiles and alerts are always available on a running server. No route answers `402 pro_required` any more (JQ-840, retired). `GET /api/v1/capabilities` keeps `pro` (always `true`) and `pro_lapsed` (always `false`) for consoles and SDKs built earlier.
- Builds need no GitHub token. Remove `--secret id=github_token,...` from your `docker build` commands, `--build-secret github_token=...` from `fly deploy` and `GITHUB_TOKEN` from a Render service. `script/e2e` and `script/sdk-conformance` no longer make a Pro key.

- Portal members join by invitation. An admin enters an email and a role; an address that is not a member is mailed a one-use link (7 days), and the person becomes a member only by accepting it while signed in to the account that owns the address. `PUT /v1/tenant/access/:id` answers `{"invited": true|false}` and no longer `422 account_not_found`: the answer is the same whether or not the address has an account. New routes: `GET /v1/tenant/invitations`, `DELETE /v1/tenant/invitations/:id`, `POST /v1/invitations/preview`, `POST /v1/invitations/accept`. Changing a member's role is unchanged. Migration `20261123000001_organization_invitations`.

- The consoles' content security policy no longer allows inline scripts or `eval`: `script-src` is `'self'` plus the SHA-256 of each inline script of the build being served (the self-hosted console, the setup page and the portal). A console directory replaced while the server runs needs a restart for its new hashes.
- The portal never links a single sign-on identity to an existing account by email: `link_by_email` in the providers file is ignored (a warning at start), and an address that already has an account answers `403 sso_link_required`. The self-hosted setting `JOOBQUI_OIDC_LINK_BY_EMAIL` is unchanged.
- The portal sends a mail again, up to two more times, when the mail server's refusal is temporary; a permanent refusal is not retried.
- The serving portal cancels a database statement that runs longer than 30 seconds (`statement_timeout` on its connections; a value in `DATABASE_URL` wins), and stops its trial sweeps at shutdown.
- Logs: session ids are cut to 8 characters and the per-request session lines moved to debug; mail log lines carry no address.
- Portal console: the sign-in form shows the organization field only when single sign-on is on, and the licence text says one licence per server with unlimited accounts.
- Website: link previews (Open Graph and Twitter tags with an image), and a Changelog link in the footer. The privacy policy's storage table lists `nuxt-color-mode` and `joobqui.billing`.

- Release images (`:vX.Y.Z`) are signed with cosign (keyless, by digest) and carry an SBOM and build provenance; the release run prints a vulnerability scan of both images. `release-image.yml` shows the `cosign verify` command.
- Every workflow action is pinned to a commit, and Dependabot proposes updates to them and to the JavaScript packages weekly.
- Portal operations: a nightly encrypted backup of the licence database that is restored and checked before it is kept (`portal-backup.yml`), and a 15-minute check of the portal and the website with a daily check of certificates and backup age (`portal-uptime.yml`). Both are described in `OPERATIONS.md`.
- The hosted portal's sign-up is open (`JOOBQUI_SIGNUP_POLICY: open` in `render.yaml`).
- The control plane's Fly.io instructions use a configuration file of their own: the repository's `fly.toml` is the self-hosted server's.

- The 14-day trial is a licence, not a key: **Start 14-day trial** licenses the organization for one server until the trial ends, and that server connects (Sign in with JoobQ) and checks in like a paid one. Its Pro key is bound to it, lasts a day, is renewed at each check-in and never outlives the trial. The portal no longer hands out a trial key to paste; a key issued before this keeps working until it expires. `POST /v1/licensing/pro-token` answers `token: null`, and the licensing status carries `trial_until` and `trial_used`. Checkout is open during a trial, and a paid subscription ends it. An organization that already has a licence gets `409 subscription_already_active` instead of a trial.
- A trial Pro key that names a server is refused on any other server.
- An invoice settled in full from the customer's credit balance (no card charge) now counts as paid, so a credit note or a plan change no longer locks a paying customer out. An invoice for nothing still licenses nothing.
- The portal mails an organization's admins once when a renewal payment fails (with the date the grace ends) and once when the licence stops being active. The trial mails say they are one-time notices.
- SDK packages name the public repository `azutoolkit/joobq-sdks` for source and issues, and Java, .NET and Elixir install from it until their registries carry them. The publish workflow copies `sdks/` there at each release once its deploy key exists.
- The portal process drops the build's `GITHUB_TOKEN` from its environment at start.

- A self-hosted server keeps its 7-day offline grace across a restart: a process that starts while the portal is unreachable resumes the grace from the last licence the portal renewed (what is left of the 7 days, never a new week), instead of locking the console at its first failed check-in. Failed check-ins are logged with the hours of grace left.
- Instance limits are enforced by default: the portal withholds the Pro key from instances above a licence's limit (Pro: 2 per deployment) from the second check-in in a row. The licence itself still renews. `JOOBQUI_INSTANCE_LIMIT_ENFORCE=false` leaves only the flag and the mail; `platform:instance-limit` raises a customer's limit.
- Checkout sells one subscription per customer: it answers `409 subscription_exists` while Stripe holds a subscription that is not cancelled, hands back the session already open for the same plan and expires one open for another plan. Enterprise is never sold through Checkout, whatever prices are configured.
- The portal sends security headers on every answer (a content security policy, `X-Frame-Options: DENY`, `nosniff`, a referrer policy, HSTS in production) and logs an unexpected failure with its request id and exception class. The website sends `X-Frame-Options`, `frame-ancestors` and HSTS.
- With a live Stripe key the portal refuses to start without a usable Pro signing key, `SMTP_HOST`, `SMTP_FROM` and `JOOBQUI_MAIL_POSTAL_ADDRESS`. Portal mail no longer falls back to a placeholder sender.

- JoobQ 0.8.2: the server pins it. JoobQ now fires the YAML `schedulers:` entries itself when a worker forges; the
  `--worker` process turns that off (`Schedules::Runner.take_over_yaml_schedules!`) because its own runner fires them and
  honours a pause. Do not set `JOOBQ_FIRE_YAML_SCHEDULERS=true` on a worker: every schedule would run twice (the worker
  refuses to start if it is set). JoobQ 0.8.2 also tightens its cron validation for every process: a pattern with a bare
  `N/M` field, an out-of-range value or `*/0` now fails the configuration load (they never ran); `*/N` is now accepted.
  A custom process that forges JoobQ with this server's configuration file must set
  `JoobQ.config.fire_yaml_schedulers = false` too, or its schedules run beside the worker's.

- The SDK gateway refuses a named workflow namespace's engine queues (`<namespace>.wf_activities`, `...~<set>`, `...:<task queue>`) for jobs, schedules and polls, as it already did for `wf_activities` (#130). A queue of an SDK that happens to use such a name stops working: rename it.
- The control plane deletes Pro usage reports (`pro_usage_reports`) older than 90 days, in batches of 500 by its maintenance sweep, so the table no longer grows without bound (#127); migration `20261121000001` adds the `reported_at` index the delete uses (a plain `CREATE INDEX`: check-ins that write a usage report wait while it builds). The Privacy Policy's retention section says so

## 0.8.0

### Added
- The console's "Connect a self-hosted server" section shows the `docker run` command for the self-hosted image and links the quickstart.
- Portal mail carries the company's postal address in its footer (`JOOBQUI_MAIL_POSTAL_ADDRESS`).
- Checkout and the billing portal follow a Stripe custom domain (`JOOBQUI_STRIPE_HOSTED_DOMAIN`, for example `pay.joobq.io`).
- The legal pages (Terms, Privacy, Refund, DPA, Subprocessors, Acceptable Use) are published without the draft banner.

### Changed
- The server and the nine SDKs are versioned together (0.8.0); JoobQ Pro is 0.8.0 and JoobQ 0.8.1 (the same minor; 0.8.1 fixes a migration bug, see below).
- **Breaking: the server moves to the `joobq:v1:` Redis keyspace of JoobQ 0.8.1 and JoobQ Pro 0.8.0 (`JoobQ::Keys`).** A queue's waiting list is `joobq:v1:queue:<name>` (it was the bare queue name), and the delayed set, dead letters, retry locks, processing lists, counters, pause and concurrency flags, worker registry and event stream are under `joobq:v1:` too. The job browser, the queue list, the counters and the SDK gateway read and write only those keys, so a Redis that holds only the old keys shows no waiting jobs, dead letters or counters until it is migrated. SDK jobs and batch callbacks are written to the v1 list with `"v": 1`. The gateway's own `joobqui:*` keys and the `joobq:unique:*` locks do not move. **Upgrade:** stop every process (server, `--worker`, Pro `Worker`), run `joobqui-selfhosted keyspace:migrate --dry-run` and then `keyspace:migrate --all-found` once it lists only your queues (else `--queue NAME`; stop the SDK workers too, after their leases settle; in Compose `docker compose ... run --rm app ./joobqui keyspace:migrate`), then start: see [Upgrading](https://www.joobq.io/docs/operate/upgrading#moving-to-joobq-0-8).
- New task `keyspace:migrate [--queue NAME]... [--all-found] [--leave-unnamed] [--dry-run] [--ignore-leases]` moves a Redis from before JoobQ 0.8 to the v1 keys (it refuses while a JoobQ worker has a heartbeat or an SDK lease has not expired, and cannot see the server, the SDK workers or the Pro workers, which you stop first; without `--queue`, `--all-found` or `--leave-unnamed` it moves nothing and exits 1 when it finds lists nobody named; audited as `keyspace.migrate`). A server or `--worker` that starts on an unmigrated Redis logs an error naming it.
- The gateway no longer settles leases that a pre-0.7 gateway claimed into JoobQ's shared `processing` list (a clean-up that was due after 0.7.0), so go through 0.7 first or drain the SDK leases before moving.
- `POST /auth/signup` requires `accept_terms: true` (else `422 terms_not_accepted`, JQ-8003); the console's sign-up form has the Terms checkbox, and each acceptance is recorded with the Terms version (`terms_acceptances`).
- Checkout records the Terms version in its metadata and can require Stripe's Terms checkbox (`JOOBQUI_STRIPE_TERMS_CONSENT`, off by default); add `checkout.session.completed` to the Stripe webhook events.
- Pro sells additional deployments without a product cap (a technical ceiling of 100 remains); they are still added by hand.
- The setup page says why a public address was refused (it must be an https address) instead of a generic message.
- The console's Pro and lapsed flags follow the licence while the server runs.

## 0.7.2 - 2026-11-18

### Added
- `/healthz` (liveness) and `/readyz` (Redis, PostgreSQL and migrations) on the self-hosted server, answered before the licence gate.
- One registry of error codes, `JQ-xxx`, for JoobQ, JoobQ Pro, the console and API, and all nine SDKs; every API error carries `jq_code` and `docs_url`, and each code has a page at `/errors/JQ-xxx`.
- 14-day Pro trial: the trial key alone runs a self-hosted server (paste it on the setup page; the console shows the days left), and a checkout mode switch (`JOOBQUI_CHECKOUT_MODE=closed|open`) with trial start, reminder and end mails.
- Enterprise audit streaming to a SIEM (`JOOBQUI_SIEM_URL`, Settings, Audit streaming).
- An Elixir SDK, the ninth; `X-JoobQ-SDK` version headers and a minimum SDK version (`JOOBQUI_SDK_MIN_VERSION`).
- The Redis TLS server name is verified, with a clear message when it does not match.
- A security and reliability brief, and a footer on both sites that links every legal page.

### Changed
- A server keeps its last Pro key through an unpaid lapse and a restart: new Pro work is refused after the grace period, work in flight and protections continue.
- The server and the nine SDKs are versioned together (0.7.2).

See [Upgrading](https://www.joobq.io/docs/operate/upgrading) before moving from an earlier build, in particular the JoobQ 0.7 note: stop every older worker first.
