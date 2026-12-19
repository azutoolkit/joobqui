# JoobQ documentation site: plan

The documentation site for JoobQ Core, JoobQ Pro, the eight SDKs and the self-hosted JoobQUI console. Source in
`docs/site/` (VitePress), facts in `docs/features.yml`, `docs/snippets.yml` and `docs/reference-data.yml`, generators and
gates in `docs/scripts/`, wrappers `script/docs-generate` and `script/docs-check`, CI in `.github/workflows/docs.yml`.

Rule: a page states only what the code at the documented commit does. Code samples are regions of the conformance workers
(`examples/conformance/<lang>/`), which `script/sdk-conformance` runs against a real server. Anything not on master is
"coming" or left out (nothing is "coming" in `features.yml` today: E3.3 batch 2 and the SDK Pro batches have shipped).

## 1. Why VitePress, next to the two existing doc systems

The repository already had (a) the GitBook pages in `docs/*.md`, which `frontend/scripts/generate-documentation-catalog.mjs`
turned into the console's in-app catalog (removed in `050cba8`: the console's Documentation link now opens
https://www.joobq.io/docs/), and (b) the Astro marketing site in `website/`, which shows that catalog and the
JoobQ book of the `azutoolkit/joobq` repository. Neither could take generated reference pages, nine-language tabs fed from
the conformance workers, or the gates below without changing `website/` or `frontend/`, which this workstream does not
touch. The VitePress site lives in `docs/site/` (its own `.gitignore` opts it back in), does not change the GitBook pages.

**Decided: the VitePress site is served at /docs.** The website (`website/`, Render service `joobq-website`) builds it
with `website/scripts/build-docs.mjs` (after `astro build`: `npm ci`, the generator, `vitepress build` with
`DOCS_BASE=/docs/`) into `website/dist/docs`, with redirect stubs for every old `/docs` URL of the JoobQ book and the
console catalog (`website/scripts/docs-redirects.json`). The Astro docs, the book download and the catalog copy are gone
from the website, and the console's in-app catalog is gone too (`050cba8`). The website's Self-hosted pages were merged
into `operate/`, its Control plane pages became `control-plane/`. Pages are built as `page.html` (`cleanUrls: false`):
Render static sites serve no extensionless `page.html`, so `/docs/page` is a stub too.

## 2. Structure

| Section | Pages |
|---|---|
| Start | Introduction (`index.md`), Quickstart (Docker Compose of `deploy/selfhosted.compose.yml`) |
| Evaluate | Understanding JoobQ, Architecture and deployment, Security model, Licensing: Core and Pro, Feature matrix |
| Self-hosted server (`operate/`) | Four chapters. Deploy (`operate/deploy/`: how a deployment comes up, Docker Compose, a single container, unattended install, TLS and proxies, first sign-in). Scale (`operate/scale/`: more instances, capacity). Manage (start/check/stop, settings, licence, access, monitoring, backups and retention, secrets, auditing, upgrading). Troubleshoot (`troubleshooting/`: server start, setup and licence, sign-in and access, capacity, recovery) |
| Licensing (`licensing/`) | The link between a server and the JoobQ portal, for customers: how licensing works, access the portal, register a server, manage licences and servers, JoobQ Pro keys; troubleshooting in `troubleshooting/licence.md`. Platform-admin features stay in `docs/control-plane/` (maintainers) |
| Workers (`workers/`) | The same four chapters for SDK workers: Deploy, Scale, Manage, Troubleshoot (`troubleshooting/workers.md`). These two sections do not describe Crystal workers or the image's `--worker` |
| Control plane | The portal, Account and organization, Licences and deployments, Trial and paid Pro keys, Admins/settings/audit, Portal security |
| Develop | SDKs (install, connect, worker loop), Jobs, Unique jobs, Queue throttling and controls, Rate limiting, Batch enqueue and batches, Dead letters, Payload encryption, Middleware and request context, Schedules, Alerts, Comparisons |
| Workflows (Pro) | Durable workflows, Parallel/sequence/after, Retries/timeouts/heartbeats, Sagas, Signals and timers, Queries and client reads, Operating runs, Coming next |
| Guides | How-to guides, Best practices, Troubleshooting (`troubleshooting/index.md`: a table from symptom to page) |
| Reference (generated) | Configuration, REST API, Command line, Error codes, Roles and permissions, Feature matrix, Pro features index |

Components: `::: code-group` tabs (one language choice for every tab group, remembered in `localStorage`
`joobq-docs-language`, `theme/index.ts`), `<ProNote />` (the Pro badge, what happens without a key, the "Get a licence"
link), VitePress's `<Badge>` for Pro routes and sections, VitePress local search.

## 3. Feature inventory

`docs/features.yml` is the inventory: one row per feature with its tier (`core`/`pro`), page, status (`shipped`/`coming`),
languages, the conformance scenarios that check it, and where it was verified. The feature matrix and the Pro index are
generated from it. The first review pass (section 5) corrected the user's draft table as follows. (The table records
that pass. From 0.9.0 JoobQ Pro is part of the `joobq` shard and needs no key: what the rows say about a Pro key, the
licence check and `402 pro_required` holds for builds before 0.9.0 only.)

| Draft claim | What the code says | Where checked |
|---|---|---|
| Batches with completion callbacks: Pro, Crystal only | Confirmed at the time. `JoobQPro::Batch` (`on_complete`/`on_success`/`on_failure`) needs `Durable::Batches`, whose constructor checks the licence; `POST /sdk/jobs/batch` is Core batch enqueue. **Since shipped for the SDKs**: `POST /sdk/batches` and `GET /sdk/batches/:id` (`create_batch`, `get_batch`, `SdkBatches`), feature `pro-batches-sdk`, conformance `job_batch` | joobq-pro v0.4.1 `src/batches/batch.cr`, `src/durable/batches.cr`; `src/endpoints/api/sdk_endpoints.cr` |
| Workflow schedules: "SDK register_schedule workflow kind" | **Wrong.** All 8 SDKs send `kind: "job"` only (CONTRACT: "not exposed by the SDK clients"). The raw gateway route accepts `kind: "workflow"` (Pro, `402` without a key; `503 unavailable` when the server started without one); the console/API creates them (`POST /workflow-schedules`, admin) | `templates/sdks/*` (register_schedule bodies), `sdk_gateway.cr` (`register_workflow_schedule`) |
| Queue throttling Core, "queue config" | Core, but **for SDK queues only where the gateway's own JoobQ configuration defines the queue** (`JoobQ.config.queues[queue].throttle_limit`). YAML queues are not instantiated into `config.queues`, and SDK-only queues are not defined in the shipped server, so an SDK-only deployment cannot configure a throttle today (documented as a warning; reported as a gap) | `sdk_gateway.cr` (`claim_tasks`, `queue_throttle`); joobq v0.5.6 `config_mapper.cr`, `queue_factory.cr`; `src/initializers/joobq.cr` |
| Alerts Core | **Wrong: Pro.** The alert manager is a Pro object (`Licensing.require!("alerting")`); without a key the `/alerts*` routes are not registered. Notification-channel routes exist either way | `src/services/api/server.cr` (`alert_rules`), joobq-pro `docs/licensing.md` |
| Payload encryption, retries, DLQ, cron schedules, middleware: Core, all 9 | Core: confirmed. "All 9" is not accurate for every one: SDK worker middleware is the 8 SDKs (Crystal's JoobQ middleware is a different contract, n/a in conformance); SDK schedule registration is the 8 SDKs (Crystal uses YAML schedulers) | `script/sdk-conformance` (`NotApplicable` for the native worker) |
| Unique until_executing/until_executed: Pro, all 9 | Pro, **the 8 SDKs** through the gateway (`job_unique_mode`, n/a for Crystal, which has JoobQ Pro's own `UniqueJobs` API). Only `until_executed` is checked by conformance. `until_executed` frees the lock **on successful completion only**: a dead job keeps it until its TTL (the brief said "completion/death") | `sdk_gateway.cr` (`complete_task`, claim), `sdk_job_writer.cr` |
| Rate limiting Pro, all 9 | Pro, the 8 SDKs (Crystal calls `JoobQPro::RateLimiter` directly). Answers `200 {allowed, retry_after_ms}`, never 429; checked on every call | `sdk_gateway.cr` (`rate_limit`), `sdk_requests.cr` |
| Workflows (engine, sagas, signals, timers, queries, step options): Pro, all 9 | Confirmed (all wf_* scenarios run for all 9 languages) | `script/sdk-conformance` |
| Workflow client reads: Pro, all 9 | Pro, **the 8 SDKs** (n/a for Crystal, which uses `Workflows::Client`) | `script/sdk-conformance` (`wf_client_read`) |
| Search attributes, build ids, archive: console/API, build ids admin-only | Confirmed: promote/retire/re-pin are admin; attribute registration is admin; setting attributes and archive replay are operator. Build ids are for joobq-pro (Crystal) workers (`JOOBQ_PRO_BUILD_ID`); the server's conductor runs with no build | `spec/golden/openapi.json` (`x-required-role`), `server.cr` |
| Batch enqueue Core, all 9 | Core, **the 8 SDKs** (`enqueue_many`); no conformance scenario checks it (still true) | `templates/sdks/*`, CONTRACT "Batched calls" |
| Core vs Pro "402 on every Pro route" | Two kinds: SDK gateway routes answer `402 pro_required` (12 routes, three conditionally); the console's Pro routes are **not registered** without a key (they answer like unknown paths). The server builds Pro objects at start: a key that arrives later needs a restart | `gatedGatewayRoutes()` / `proOnlyConsoleRoutes()` in `docs/scripts/sources.mjs` |
| `expires_ms`/`timeout_ms` "carried to the worker" (CONTRACT) | **Not at this commit.** Both are stored on the job, but the leased task (`SdkLeasedTask`) carries neither and the gateway does not check `expires` at claim; JoobQ's reaper only scans the queues a Crystal `--worker` defines. Documented as a warning; reported as a code/contract gap | `sdk_job_writer.cr`, `src/responses/api/sdk_views.cr`, joobq `expired_job_reaper.cr` |

Also found while verifying (reported, not changed): the console catalog (`frontend/utils/documentationCatalog.ts`, since
removed) was stale against `docs/reference/worker-sdk.md` on master (regenerating it changed 2 lines); README says the web process only lists
YAML schedules, but `src/app.cr` runs the schedule runner in the web process too (config/README.md is right); OPERATIONS.md
lists `doctor`/`migrate` as CLI tasks (they are argv commands of `src/app.cr`, not `JoobQUI::Cli` tasks); `JOOBQUI_API_TOKEN`,
`JOOBQUI_API_TOKEN_ROLE` and `JOOBQ_CONFIG_PATH` are read but not in `deploy/selfhosted.env.example`.

## 4. Phases

| Phase | Content | Status |
|---|---|---|
| 1 | Skeleton (VitePress, theme, tabs, `<ProNote />`, search), generators (configuration, REST API, CLI, errors, roles, feature matrix, Pro index, snippets), region markers in the 9 conformance workers (comments only), gates, CI workflow, this plan | done |
| 2 | Evaluate and Operate pages, Quickstart, Licensing: Core and Pro, the 402 troubleshooting entries | done |
| 3 | Develop pages for every shipped inventory row, with tabs from the workers, option tables, Core/Pro notes, the no-licence behaviour, gotchas; the comparison tables | done |
| 4 | Troubleshooting entries, how-to guides, best practices | first set done; more as questions come in |
| 5 | E3.3 batch 2 pages (child workflows, scopes, updates, continue-as-new, change gates, only_if, compensation on waits: `develop/workflows/constructs.md`, `scopes-updates.md`) and the SDK Pro batches (`develop/batches.md`) | done |

## 5. Review passes

1. **Draft review** (before writing): every row of the draft table checked against the code; corrections in section 3.
2. **Page review** (after writing): each page re-read against its sources; claims that could not be traced to code were
   removed or reworded. Examples: "terminate does not compensate" (removed: not stated by the code read), "a handler with no
   job type fails as non-retryable" (true for Python only: removed), "middleware wraps engine-sent steps" (only verified for
   Python: the page says the contract does not specify it), the timeout of an engine-conducted signal wait (`StepTimedOut`,
   kind `signal_wait`, checked in joobq-pro's reconciler), "the batch is audited before 402" (it is not; the schedule route
   is audited before its 402: the Pro index says so).

## 6. Generators (`docs/scripts/generate.mjs`, sources in `docs/scripts/sources.mjs`)

| Output | Source |
|---|---|
| `site/reference/configuration.md` | `deploy/selfhosted.env.example` (sections, comments, defaults) + `reference-data.yml` `config_extra` |
| `site/reference/rest-api.md` | `spec/golden/openapi.json` (method, path, role, summary, success status, body fields), Pro badges from the Pro index |
| `site/reference/cli.md` | `USAGE` of `src/cli/self_hosted_cli.cr` + `reference-data.yml` `commands` |
| `site/reference/errors.md` | the Errors paragraph of `frontend/docs/api-contract.md` + `Failure.new(status, code)` of `src/handlers/licensed_gate.cr` |
| `site/reference/roles.md` | `x-required-role` of every operation |
| `site/reference/feature-matrix.md` | `features.yml` + `SCENARIOS`, the native n/a cells of `script/sdk-conformance`, `known-gaps.json` |
| `site/reference/pro-index.md` | `SdkGateway` methods that raise `ProRequired` (directly or through a helper), mapped to routes through `sdk_endpoints.cr`; the resources `Api::Server` routes inside `if pro_client` plus the alerts; `reference-data.yml` `pro_gateway_routes` for the conditions |
| `site/snippets/*.md` | `snippets.yml`: one tab per language from the marked region (`// #region NAME` or `# region NAME`), or the reason it is missing |

## 7. Gates (`docs/scripts/check.mjs`, run by `script/docs-check` and `.github/workflows/docs.yml`)

- **features**: every row has a page; a Pro row's page carries `<ProNote />`; a coming row's page says so; every named
  scenario exists and every scenario is named by a row.
- **pro**: the gated gateway routes found in the code equal the routes `reference-data.yml` explains (both ways); every
  licence-only console route is in the OpenAPI document; every gated route is in the generated Pro index.
- **snippets**: every region exists where `snippets.yml` expects it (and is not present where it says missing); pages
  include only known groups and never import code directly.
- **drift**: every `JOOBQUI_*`/`JOOBQ_*`/`REDIS_*`/`SMTP_*` name in `src/` is documented (or listed as control-plane only);
  CLI tasks match `USAGE`; each argv command's match string is in its file; every documented error code is in `src/`
  (Azu's own codes excepted); every `/api/v1/sdk/*` route and every public method of the Python reference SDK is named on a
  hand-written page (transport methods are listed in `reference-data.yml`).
- **images**: every `<Screenshot>` has both theme files and alt text; every Markdown image has alt text and exists; every
  screenshot file is shown by a page.
- **links**: relative links and their anchors resolve; GitHub links to this repository name files that exist. VitePress's
  own dead-link check fails the build too.
- **build**: `vitepress build site`.

The gates were checked to fail: removing a route's note, a region marker or a Pro page's badge each turns the check red.
GitHub Actions billing is blocked at the time of writing, so the workflow is there but the gates are run by hand.

## 8. Look: fonts, tabs, diagrams, screenshots, audience pages

- **Fonts**: Inter (text) and JetBrains Mono (code, tab labels, eyebrows, sidebar groups), self-hosted from the pinned
  `@fontsource-variable/inter` and `@fontsource-variable/jetbrains-mono` 5.3.0 (the website's and the console's pair), set
  through `--vp-font-family-base` / `--vp-font-family-mono`. The theme extends `vitepress/theme-without-fonts`.
- **Tabs**: every SDK sample is a `::: code-group` from `snippets.yml`; one language choice for the whole site (section 2).
  `sources` in `snippets.yml` lets a group's region live in another file of the worker: `sdk-install` is the line(s) by
  which each conformance worker references its SDK (`go.mod`, `Cargo.toml`, the `.csproj`, Java's `run.sh`, the
  imports of the others). Pages without SDK code (alerts, batches, throttling, operations) have no tabs: no worker has
  `enqueue_many` or alert code to show.
- **Diagrams**: a ```` ```mermaid ```` fence becomes `<Mermaid>` (`theme/Mermaid.vue`, `mermaid` pinned in `package.json`),
  drawn in the browser in the site's colours and fonts and redrawn on a theme switch. Each was checked against the code:

  | Page | Diagram | Checked against |
  |---|---|---|
  | `evaluate/architecture.md` | processes and stores | the page's process table, `src/app.cr`, `deploy/selfhosted.compose.yml` |
  | `operate/deploy/compose.md` | the Compose deployment | `deploy/selfhosted.compose.yml`, `deploy/Caddyfile.selfhosted` |
  | `evaluate/licensing.md` | which answer a request gets; the licence over time (15 min heartbeat, 7-day grace) | `src/handlers/licensed_gate.cr`, `DeploymentVerifier` in `src/services/licensing/client.cr` (`GRACE_WINDOW`, `handle_unreachable!`, `start_background_heartbeat!`) |
  | `develop/jobs.md` | job lifecycle | `src/services/api/resources/sdk_gateway.cr` (`fail_task`, `reap_expired_leases`, `reenqueue_with_backoff`, the claim script) |
  | `develop/index.md` | worker transport sequence | the page's text, `sdks/python/joobq/__init__.py`, `templates/sdks/CONTRACT.md` |
  | `develop/workflows/index.md` | engine-conducted step sequence | the page's text, `sdk_gateway.cr` (`complete_task` through `RemoteActivities`), `sdk_endpoints.cr` |
  | `develop/workflows/sagas.md` | saga compensation | the `wf-saga` region of the conformance workers (`reserve`, `charge`, `release`) |
  | `develop/workflows/constructs.md` | continue-as-new chain | the `wf-continue-as-new` region and its `count` handler, `script/sdk-conformance` (`loop` with `n = 0`) |
  | `control-plane/index.md` | organization, licence, deployments | `src/db/control_plane_schema.cr` (`organizations`, `organization_memberships`, `billing_accounts`, `licensed_deployments`) |

- **Screenshots**: `node docs/scripts/screenshots.mjs` takes 12 console pages, light and dark, at 2x, from the console in
  mock mode (`cd frontend && pnpm install && NUXT_PUBLIC_MOCK_MODE=true pnpm dev --port 3311 --host 127.0.0.1`), with
  Playwright's Chromium (no browser download), converted to WebP in the browser. Mock data only (example.com addresses,
  documentation IP ranges, no keys). Pages show them with `<Screenshot name alt caption />`, which picks the file of the
  reader's theme. The `images` gate checks that both files exist, that every screenshot and image has alt text, and
  that every file in `public/screenshots/` is used.
- **Audiences**: the home page has three tracks (`theme/AudienceTracks.vue`), each with a landing page in `start/`
  (developers, infra and platform teams, tech directors and managers) that only routes to existing pages.

## 9. Not done here (user actions)

- DNS and TLS for the website's domain (the docs site is served by the website at /docs, section 1).
- (Done: CI's `publish-selfhosted-image` job publishes `ghcr.io/azutoolkit/joobqui-selfhosted` `:latest`, `:master` and
  `:sha-<12>` after every green master build; `release-image.yml` publishes `:vX.Y.Z` for a `v*` tag.)
- A CI-verified Quickstart: it needs a licence key, which CI does not have (the image is published now).
