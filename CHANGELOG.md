# Changelog

Releases of JoobQUI (the self-hosted server and the nine SDKs, which share one
version). Newest first. The docs site shows this file at [Changelog](https://www.joobq.io/docs/operate/changelog).
Before 0.7.2 there were no tagged releases: see the Git history.

Only the latest release is supported, and fixes (security fixes too) ship in new releases only: see
[Supported versions](https://www.joobq.io/docs/operate/upgrading#supported-versions).

## Unreleased

### Free and open source (MIT)

- JoobQUI is MIT-licensed and free. The server needs no licence and no outside service: it starts with PostgreSQL and Redis, and every feature (workflows, batches, rate limits, single sign-on, audit streaming) is on for everyone. It requires JoobQ Pro 0.9.0, which is MIT-licensed too and has no licence key.
- Removed: the licence portal and its control plane (`joobqui-control-plane`, the root `Dockerfile`, `render.yaml`, organizations, billing), connecting a server to the portal (`connect`, `disconnect`, `setup:import-license`, enrollment tokens, check-ins, the trial), `license:status` and `license:refresh`, the Licence card in Settings, `GET /api/v1/license`, "Sign in with JoobQ", the Enterprise condition on audit streaming, the seat limit and the instance limit.
- The setup page asks only for PostgreSQL and Redis. A settings file saved by an earlier version still opens; the licence and installation key in it are ignored and dropped at the next save. Upgrading needs no step: remove the variables below when convenient.
- No longer read: `JOOBQUI_ENROLLMENT_TOKEN` (`_FILE`), `JOOBQUI_PORTAL_URL`, `JOOBQUI_DEPLOYMENT_NAME`, `JOOBQUI_LICENSE_DEV_BYPASS` (and the `-Ddev_bypass` build flag), `JOOBQ_PRO_LICENSE` (`_FILE`), `JOOBQ_PRO_PUBLIC_KEYS`, and every control-plane variable (`JOOBQUI_STRIPE_*`, `JOOBQUI_AUTH_*`, `JOOBQUI_SIGNUP_POLICY`, `JOOBQUI_CHECKOUT_MODE`, ...).
- API: capabilities no longer carry `pro` and `pro_lapsed`, and `siem_streaming` is always true; the worker join bundle holds settings only; `402 pro_required`, `402 paid_license_required`, `enterprise_required` and the other licence answers are gone. Their error codes (JQ-601 to JQ-605 and 28 API codes) stay in `errors/codes.json` as retired in 0.9.0 and are never reused.
- `/api/v1/sdk/*` is unchanged: it still needs `JOOBQUI_SDK_TOKEN` and honours `JOOBQUI_SDK_MIN_VERSION`.
- Migration `20261216000001` drops the unused `authly_request_replays` table.


### Changed

- The console's content security policy no longer allows inline scripts or `eval`: `script-src` is `'self'` plus the SHA-256 of each inline script of the build being served (the console and the setup page). A console directory replaced while the server runs needs a restart for its new hashes.
- Logs: session ids are cut to 8 characters and the per-request session lines moved to debug; mail log lines carry no address.
- Website: link previews (Open Graph and Twitter tags with an image), and a Changelog link in the footer. The privacy policy's storage table lists `nuxt-color-mode` and `joobqui.billing`.

- Release images (`:vX.Y.Z`) are signed with cosign (keyless, by digest) and carry an SBOM and build provenance; the release run prints a vulnerability scan of both images. `release-image.yml` shows the `cosign verify` command.
- Every workflow action is pinned to a commit, and Dependabot proposes updates to them and to the JavaScript packages weekly.

- SDK packages name the public repository `azutoolkit/joobq-sdks` for source and issues, and Java, .NET and Elixir install from it until their registries carry them. The publish workflow copies `sdks/` there at each release once its deploy key exists.

- JoobQ 0.8.2: the server pins it. JoobQ now fires the YAML `schedulers:` entries itself when a worker forges; the
  `--worker` process turns that off (`Schedules::Runner.take_over_yaml_schedules!`) because its own runner fires them and
  honours a pause. Do not set `JOOBQ_FIRE_YAML_SCHEDULERS=true` on a worker: every schedule would run twice (the worker
  refuses to start if it is set). JoobQ 0.8.2 also tightens its cron validation for every process: a pattern with a bare
  `N/M` field, an out-of-range value or `*/0` now fails the configuration load (they never ran); `*/N` is now accepted.
  A custom process that forges JoobQ with this server's configuration file must set
  `JoobQ.config.fire_yaml_schedulers = false` too, or its schedules run beside the worker's.

- The SDK gateway refuses a named workflow namespace's engine queues (`<namespace>.wf_activities`, `...~<set>`, `...:<task queue>`) for jobs, schedules and polls, as it already did for `wf_activities` (#130). A queue of an SDK that happens to use such a name stops working: rename it.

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
