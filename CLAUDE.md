# JoobQUI - Claude Code Configuration

## Project Overview

JoobQUI is an operator console for JoobQ background job queues and JoobQ Pro workflows (JoobQ Pro is part of the `joobq` shard), built with Crystal and the Azu web framework. The service exposes a JSON + WebSocket API at `/api/v1` (described by `GET /api/v1/openapi.json`), Prometheus metrics at `/metrics`, and serves the only user interface, a Nuxt console (`frontend/`), as static files under `/ui/`. The old server-rendered HTML app (Crinja page templates, Page/Response classes, one endpoint per page, repositories) has been removed from `src/`; the one template left is Azu's error page, `public/templates/error.html`.

What the service does beyond showing queues: roles (viewer, operator, admin) on every route, an audit log, admin-managed API tokens, TOTP two-factor authentication, OpenID Connect single sign-on, password reset and email confirmation, job views and exports, schedules, alert rules with notification channels, bulk workflow operations, data retention and erasure. `README.md` explains them for users, `OPERATIONS.md` for operators, `frontend/docs/api-contract.md` is the API reference.

### Products and entry points

This repository builds three products from one source tree (targets in `shard.yml`; Dockerfiles in the root):

| Product | Target / entry | Image | What it is |
|---------|----------------|-------|------------|
| SaaS control plane | `joobqui-control-plane` / `src/control.cr` | `Dockerfile` (`CMD serve`) | Multi-tenant console backend: `src/endpoints/control_plane/`, `src/handlers/control_plane/`, `src/services/control_plane/` (organizations, members and roles, tenant management, `ControlPlane::CLI`), `src/services/identity/` (Authly sign-in), `src/services/licensing/` (billing, deployments). Uses `Azu::Auth` + `Authly` and `Azu::Endpoint` structs on `app.router` |
| Licensed self-hosted | `joobqui-selfhosted` / `src/self_hosted.cr` (builds on `src/app.cr`) | `Dockerfile.selfhosted` | The `/api/v1` stack (`src/endpoints/api/`, `src/handlers/api/`, `src/services/api/`) behind `Licensing::LicensedGate` (`src/handlers/licensed_gate.cr`); accounts in PostgreSQL (`JOOBQ_DB`, `src/db/schema.cr`) |

`src/demo_worker.cr` is a workflow worker for trying the console, started with `joobqui-selfhosted --demo-worker`. The control plane and the
self-hosted product have separate schemas, migration runners (`ControlPlane::Migrations`, `JoobQUI.migrate!`) and error types; most of
the sections below describe the `/api/v1` stack, which the Azu refactor (see `bench/BASELINE.md`, `spec/golden/`) is replacing.

**Safety net while refactoring:** `spec/golden/` pins the whole wire contract (the OpenAPI document and every route's answer for three callers);
`UPDATE_GOLDEN=1 crystal spec spec/golden/contract_spec.cr` regenerates it and the diff must be reviewed. `crystal run --release
bench/allocations.cr` measures bytes and microseconds per request.

### Tech Stack

| Component | Technology |
|-----------|------------|
| Language | Crystal >= 1.22.2 (`shard.yml`; `.tool-versions` and the Dockerfiles use 1.22.2) |
| Framework | Azu (NOT Kemal or Lucky) |
| ORM | CQL ActiveRecord models and query DSL; versioned CQL migrations under `db/migrations/` (repository root) |
| Database | PostgreSQL: accounts, API tokens, audit log, notification channels, applied migrations |
| Cache/Queue | Redis 6.2+ (JoobQ data, live event stream, session revocations, rate limits, invites, schedule state, leader leases) |
| Console | Nuxt 4 / Vue 3 / Pinia / Tailwind in `frontend/`, built with `nuxt generate` |
| Session | azutoolkit/session library (cookie store: encrypted and signed) |

## Essential Commands

```bash
# Install dependencies (every shard is public: no GitHub token needed)
shards install

# Build (shards build joobqui-selfhosted for the self-hosted server alone)
shards build

# Format code (CI runs: crystal tool format --check src spec)
crystal tool format

# Run tests: they FLUSH the Redis they use. Only against a throwaway Redis and database:
JOOBQ_ENV=test REDIS_HOST=localhost REDIS_PORT=6391 \
  DATABASE_URL=postgres://postgres@localhost:5432/joobqui_test SESSION_SECRET=spec-only-secret-0123456789abcdef0123456789abcdef \
  crystal spec
# One binary for the whole suite needs more memory than a CI runner has: CI runs four, one after the other (same
# environment, plus CONTROL_TEST_DATABASE_URL for spec/control_plane and spec/identity). A new spec directory goes in one
# of them, in .github/workflows/ci.yml too, or CI never runs it:
crystal spec --no-debug --threads 2 spec/api/[a-l]*_spec.cr
crystal spec --no-debug --threads 2 spec/api/[m-z]*_spec.cr spec/golden
crystal spec --no-debug --threads 2 spec/control_plane spec/identity spec/db
crystal spec --no-debug --threads 2 spec/*_spec.cr spec/bootstrap spec/crypto spec/e2e spec/handlers spec/schedules spec/services spec/settings spec/utils spec/workflows
# CI runs those groups through script/ci-specs, cut into programs, each compiled and run once with CRYSTAL_WORKERS=1
# (CI_SPECS_WORKERS=4 for the run that finds races). Some programs need 9 to 11 GiB to compile: CI runs the groups
# one at a time, each on the larger runner ubuntu-latest-m (16 GB; a matrix with max-parallel: 1), and the script frees the binary and the
# compiler cache after each program. A new spec directory goes in the script's files_of, or
# CI never runs it: script/ci-specs [GROUP...]
# The settings start-order smoke spec compiles a second program, so it runs on its own (CI has a step for it):
SETTINGS_BOOT_SMOKE=1 JOOBQ_ENV=test REDIS_HOST=localhost REDIS_PORT=6391 DATABASE_URL=... SESSION_SECRET=... \
  crystal spec spec/settings/boot_smoke_spec.cr

# Build the console (served by the app from JOOBQUI_UI_DIR, default public/ui)
(cd frontend && pnpm install && NUXT_APP_BASE_URL=/ui/ NUXT_PUBLIC_MOCK_MODE=false pnpm generate)

# Run self-hosted application (from the repository root). With nothing configured it serves the setup page (code in
# the log) and saves its connections and generated secrets in JOOBQUI_DATA_DIR; DATABASE_URL/SESSION_SECRET in the
# environment skip those steps (and win over saved values)
JOOBQUI_DATA_DIR=tmp/data HOST=127.0.0.1 PORT=8080 JOOBQUI_UI_DIR=frontend/.output/public ./bin/joobqui-selfhosted

# Queue workers and the schedule runner (a separate process; serves no HTTP, same environment)
./bin/joobqui-selfhosted --worker

# Self-hosted command-line tasks run instead of the server (same environment); sign-up in the console is closed by default
./bin/joobqui-selfhosted accounts:create EMAIL USERNAME [--role ROLE]  # password from JOOBQUI_ACCOUNT_PASSWORD, or asked for twice; first account is admin, later ones operator
./bin/joobqui-selfhosted accounts:role EMAIL ROLE                      # change a role; ends the account's sessions
./bin/joobqui-selfhosted accounts:erase EMAIL --yes                    # erase an account for good (--yes required)
./bin/joobqui-selfhosted accounts:mfa:reset EMAIL                      # remove an account's two-factor authentication; ends its sessions and revokes its tokens
./bin/joobqui-selfhosted invites:create [DAYS] [--role ROLE]           # a one-use sign-up invite code, 1 to 365 days (default 7), role default viewer
./bin/joobqui-selfhosted keyspace:migrate [--queue NAME]... [--all-found] [--leave-unnamed] [--dry-run] [--ignore-leases]  # move a pre-0.8 Redis to joobq:v1: (stop the server, SDK workers and JoobQ workers first; --dry-run moves nothing; audited)
# Any first argument shaped like task:name that is not one of these is refused (usage, exit 1) instead of starting the server

# End to end run of the whole stack under a real browser (see frontend/docs/e2e.md)
script/e2e

# Local stack: the licence portal and a licensed self-hosted console on https://localhost:4444/ui/ (docs/local-development.md)
script/dev-console
# Then SDK workers in 9 languages and continuous traffic against it (examples/polyglot-demo/README.md)
script/polyglot-demo

# Regenerate the 9 SDKs in sdks/ from templates/sdks/ (CI fails when the result differs from what is committed)
./bin/joobqui-selfhosted sdk:generate [--lang LANG]
script/bump X.Y.Z   # the only way to change the version (--generate rebuilds, then regenerates sdks/ and openapi/; it stops when shards or the binary is missing); script/version-check verifies it
script/errors-export [--write]   # the error-code registry errors/codes.json: JoobQ's codes are imported from the pinned JoobQ; spec/errors_registry_spec.cr checks it
# The SDK conformance suite (templates/sdks/CONTRACT.md) in every language against a real server (needs DATABASE_URL, Redis)
script/sdk-conformance [--languages python,go,...]   # --first-worker: only the Quickstart's first worker (examples/quickstart)
# Every SDK built as its registry receives it, installed into an empty directory and loaded (CI: --require-all)
script/sdk-package-check [--languages typescript,php,...]
# CI runs in its own image (ghcr.io/azutoolkit/joobqui-ci, .github/ci-image/Dockerfile, built by ci-image.yml): a job needs
# a new system package => add it there, raise .github/ci-image/TAG and the tag in ci.yml. Never apt in a job step.
# The SDK conformance workflow (sdk-conformance.yml, run on request, not part of CI) runs on the runner and installs
# with apt, with retries:
script/ci-apt PACKAGE...

# The documentation site (docs/site, VitePress): generate the reference pages, run the gates, build (Node 20+)
script/docs-check

# Console checks (in frontend/)
pnpm typecheck && pnpm test && pnpm build && pnpm test:e2e

# Docker builds (no token or build secret): the self-hosted image, the control plane
docker build -f Dockerfile.selfhosted -t joobqui-selfhosted .
docker build -t joobqui .
# Self-hosted with its own PostgreSQL and Redis (only input: POSTGRES_PASSWORD in deploy/.env)
docker compose -f deploy/selfhosted.compose.yml --env-file deploy/.env up -d

# Deploy to Fly.io
fly deploy
```

## Directory Structure

```
src/
├── joobqui.cr  app.cr  self_hosted.cr  control.cr  demo_worker.cr
├── initializers/       # api.cr, authly.cr, azu.cr, boot.cr, boot_checks.cr, control_plane.cr, cookies.cr, database.cr, joobq.cr, payload_keys.cr, secret_check.cr, secret_files.cr, session.cr, shutdown.cr, redis/{config.cr,store.cr}
├── db/                 # schema.cr, control_plane_schema.cr, identity_schema.cr (the timestamped migrations are in the root db/migrations/, plus db/migrations/control_plane/)
├── models/             # CQL models (structs): AccountRecord, AuditEventRecord, MfaRecoveryCodeRecord, NotificationChannelRecord, TokenRecord; UserSession; persistence/atomic_writes; control_plane.cr and control_plane/
├── requests/           # NoInput (no_input.cr), Api::Contract & Served (contract.cr), api/ (*_requests.cr, admin_body.cr, reread_body.cr, workflow_body.cr), control_plane/ (*_requests.cr)
├── responses/          # Api::Json(T) (json.cr), Api::Request & Api::Redirect (http_response.cr), api/ (views.cr, job_views.cr, workflow_views.cr, workflow_build_views.cr, notification_views.cr), control_plane/ (json_response.cr)
├── endpoints/          # web/ (main.cr, account.cr), api/ (/api/v1 Azu::Endpoint structs, saas_auth_endpoints.cr, operations_endpoints.cr), control_plane/ (health, openapi, identity, onboarding, console, management, operations, jobs, licensing endpoints)
├── channels/           # stream_channel.cr (StreamChannel < Azu::Channel for the live feed)
├── handlers/           # stack.cr, session_handlers.cr, probes.cr, joobq_guard.cr, static_ui_handler.cr, licensed_gate.cr, api/ (handler.cr, rescuer.cr, audit_recorder.cr, metrics_handler.cr), control_plane/ (http.cr, auth_handler.cr, operations_gateway.cr)
├── services/           # AccountService, AccountDirectory, AccountGovernance, AccountRecovery, SessionsService, AccountStanding, MfaGate, MfaStore, SecurityReset, AuditStore, ChannelStore, TokenRepository, EmailService, SmtpClient, SsoAccounts, BaseService, api.cr & api/ (server, errors, role, auth, access, audit, mfa/, notifications/, sso/, resources/, ...), control_plane/, identity/, licensing/, operations/, schedules.cr & schedules/, joobqui/
├── jobs/               # Job definitions (JoobQ::Job): email_job.cr, fail_job.cr, sealed_email_job.cr, test_job.cr
├── workflows/          # smoke_test.cr and demo/ (ledger_close.cr, order_fulfilment.cr)
├── cli/                # self_hosted_cli.cr (accounts/invites tasks) and control_plane_cli.cr (ControlPlane::CLI)
└── utils/              # account_tokens.cr, bounded_ttl_cache.cr, lease.cr (Lease, Leader, Leaders), mail_palette.cr (the colours of every mail), session_revocations.cr
frontend/               # The Nuxt console (pages, components, stores, services/api, docs/)
config/                 # JoobQ YAML configuration (joobq.production.yml)
script/e2e              # End to end run against the real stack (also dev-console, polyglot-demo, sdk-conformance, docs-check)
sdks/                   # The 9 generated SDKs (python, typescript, ruby, go, rust, java, php, dotnet, elixir): never edit by hand
templates/sdks/         # Their Crinja templates and CONTRACT.md, the worker contract every SDK implements
examples/               # conformance/<lang>/ (the workers script/sdk-conformance drives), quickstart/<lang>/ (the docs Quickstart's first worker, whole files shown as the `first-worker` sample) and polyglot-demo/
openapi/                # joobq-sdk.openapi.json, written by `joobqui-selfhosted sdk:openapi`
docs/site/              # The customer documentation site (VitePress), served at https://www.joobq.io/docs/
website/                # The joobq.io website (Astro)
spec/                   # Crystal specs: api, bootstrap, control_plane, crypto, db, e2e, golden, handlers, identity, schedules, services, settings, utils, workflows, top-level *_spec.cr, support/ (helpers)
OPERATIONS.md           # Runbook for operators
public/                 # templates/error.html (Azu's error page); the Dockerfile adds public/ui (the built console)
```

## Architecture Patterns

### 1. API Resource Pattern

Resources live in `src/services/api/resources/`. Each is a plain class whose `routes(router : Azu::Router)` method registers its endpoints on the API's private Azu router; `Api::Server#initialize` (`src/services/api/server.cr`) builds that router (an `Azu::Configuration` and `Azu::App` of the API's own), creates every resource and calls `routes`.

- An action is an `Azu::Endpoint(Request, Response)` struct in `src/endpoints/api/<resource>.cr` (`include Served` after it), built with its dependencies, and registered with `router.endpoint(Endpoints::X::YEndpoint.new(self), prefix: Handler::PREFIX)`. The struct declares its own route and rules next to the includes (see below). A request body is a struct in `src/requests/api/` that includes `Api::Contract` (required fields non-nilable, one `validate` per field); an endpoint with no input uses `NoInput` (`src/requests/no_input.cr`)
- Route parameters: `params["name"]` in an endpoint (already URL-decoded); query: `api.int`, `api.text`; the call's `Api::Request` (principal, audit) is `api`
- Wire shapes are `JSON::Serializable` records in `Api::Views` (mirroring `frontend/types/`), null fields emitted
- Failures: raise a subclass of `Api::Error` (`Invalid` 422, `NotFound`, `Conflict`, `Forbidden`, `TooManyRequests`, `Unavailable`, ...). Azu's error format turns it into `{ "error": { "code", "message", "details", "request_id" } }`
- Every route needs authentication, except those listed in `Api::Handler::PUBLIC` (`GET /capabilities`, `GET /openapi.json`, `POST /session`, `POST /session/mfa`, `POST /accounts`, the four recovery routes, and the two single sign-on routes)
- Cookie sessions must send `X-Requested-With: joobqui` on state-changing requests; bearer tokens are exempt
- `config.api_defaults!` (`AzuAuth.configure`): a request with a body must declare `Content-Type: application/json` (else `415 unsupported_media_type`; a call without a body needs none), the error envelope, 405 with `Allow`, no method override

**What an endpoint declares.** Next to `include Azu::Endpoint(...)` and `include Served`, an endpoint states its route and rules with Azu's macros: `get "/queues"` (the path is below `/api/v1`; `:name` parameters), `require_role :admin`, `public!`, `enrolment_exempt!`, `summary "..."`, `description "..."` and `success_status 201|204` (the status the document gives; the endpoint still sets it with `status` in `call`). The default role is the verb's: `viewer` for `get`, `operator` for the others (Azu's `role_hierarchy :viewer, :operator, :admin`), so a new write route is operator-only unless it says otherwise. Say `require_role :admin` for anything that manages access or reads sensitive state (users, tokens, audit, notification channels), and `require_role :viewer` explicitly for the few state-changing routes any signed-in caller may make (sign-in, sign-out, the caller's own two-factor calls, the public recovery routes). Azu's router enforces it (`403 forbidden_role`) after authentication and before the action. An endpoint registered twice with different constructor arguments (pause/resume) declares only what both share and is registered at the call site: `router.post("#{Handler::PREFIX}/queues/:name/resume", PauseEndpoint.new(self, false), summary: "...")`. A struct that can be built without arguments is registered by its verb macro on the process's own `Azu::App.default`: give it a constructor argument.

**The OpenAPI document is Azu's.** `GET /api/v1/openapi.json` is `Azu::OpenAPI.document` over the API's app: request bodies come from the `Contract` structs, answers from the response type (`Api::Json(T)` is described by `T`, which must be `JSON::Serializable`; a response that is not serializable has no schema), roles from `require_role` (`x-required-role`, and `security`). Every route needs a `summary`; `spec/api/openapi_spec.cr` fails when one has none, or when the public and enrolment lists drift from what the endpoints declare. Query parameters read with `api.int`/`api.text` are not in the document: `frontend/docs/api-contract.md` is their reference.

**Audit every state change.** The handler records each non-GET call as `METHOD /path`. A route that wants a better row calls `req.audit(action, target, detail, actor:, role:, critical:)` early in the action (so a failure is recorded too) and may set `note.detail`/`note.outcome` later. `critical: true` first writes a `pending` intent row and refuses the action with 503 if that cannot be written: use it for anything that changes who has access or what protects it (tokens, roles, activation, erasure, second factor, notification channels). Never put a body, password, token, code or URL in `target` or `detail`; clean untrusted text with `Api.clean(text, max)`. A GET that must be audited (an export of personal data) writes its own row with `@audit.record(...)`. Command-line tasks audit through `Cli.audit` (actor `cli:<user>`). Calls from environment tokens that change users or tokens go through `Api.refuse_env_token_admin(principal)` first.

```crystal
module JoobQUI::Api::Endpoints::Workers
  struct ListEndpoint
    include Azu::Endpoint(NoInput, Azu::Response::Json(Views::Items(JoobQ::WorkerInfo)))
    include Served

    get "/workers"
    summary "List the registered worker processes"

    def initialize(@workers : -> Array(JoobQ::WorkerInfo))
    end

    def call : Azu::Response::Json(Views::Items(JoobQ::WorkerInfo))
      Azu::Response::Json.new(Views::Items(JoobQ::WorkerInfo).new(@workers.call))
    end
  end
end

# in the resource:
router.endpoint(Endpoints::Workers::ListEndpoint.new(@workers), prefix: Handler::PREFIX)
```

A new or changed call must also be added to `frontend/docs/api-contract.md` and to the console's drivers (see "Console Conventions").

### 2. Credentials Pattern

`Api::Credentials` (`src/services/api/auth.cr`) is how the API signs users in, out and up, finishes a second factor or single sign-on, and resets passwords. `AccountCredentials` (`src/initializers/api.cr`) implements it on top of `SessionsService`, `AccountService` and `AccountRecovery`; it turns `AccountService::Error` into `Api::Invalid` (a 422 whose `message` carries the reasons). `NoCredentials` is the default: no password login. Sign-in is by email (`POST /api/v1/session` takes `{user, password}`, `user` being the email); emails are stored trimmed and lower-cased. A right password for an account with a second factor gives no session: the answer is `401 mfa_required` with a challenge, finished by `POST /session/mfa`.

Who may call `POST /api/v1/accounts` is the `Api::SignUp` policy (`src/services/api/signup.cr`), read from `JOOBQUI_SIGNUP` when `Api::Server` is built: `closed` (the default; an unknown value also means closed) answers `403 sign_up_closed`; `invite` needs a one-use `invite` code in the body (`403 invite_required`; `Api::Invites` keeps a SHA-256 hash of each code in Redis under `joobqui:invites:` with an expiry and the role the account gets, claims it atomically, and, if the sign-up is then refused, gives the code back with the lifetime it had left); `open` lets anyone in (as a viewer). Under `open` and `invite` each client is limited to 10 attempts per 10 minutes, checked and recorded in one step (`LoginThrottle#attempt`); behind a reverse proxy set `JOOBQUI_CLIENT_IP_HEADER` or every visitor counts as one client (`Api::Request#client`). `bin/joobqui-selfhosted accounts:create` goes straight to `AccountService` and ignores the policy.

**Credential resets.** `SecurityReset.run(account_id)` (`src/services/security_reset.cr`) is the one path for "this account's credentials can no longer be trusted": it revokes the API tokens the account made, ends its sessions (retried once) and drops the `AccountStanding` and `MfaGate` caches, and returns an `Outcome` whose `complete` is false when the tokens or the sessions could not be dealt with. A password reset (`AccountRecovery`), an admin's or the command line's removal of a second factor, and the linking of an existing account to a single sign-on identity (`SsoAccounts#link_existing`, which also replaces the password and drops the factor and recovery codes) all go through it. The command line is another process, so its cache resets reach a running server only when that server's 30 s cache entries expire.

**Account management is session-only.** Creating or revoking tokens, changing, erasing or MFA-resetting users, and changing notification channels call `Api.require_admin_session(principal)`: a stored API token, even an admin's, gets `403 session_required`; only a console session (or an admin environment token with `JOOBQUI_ALLOW_ENV_TOKEN_ADMIN`) passes. A token made by nobody (an environment token) may not be given a role in `JOOBQUI_MFA_REQUIRED_ROLES` (`403 mfa_owner_required`). A role set by an admin through `PUT /users/:id` sets `accounts.role_locked`, and single sign-on no longer changes it from the provider's groups; a token with no groups claim never changes a role.

**Job data is redacted by name.** `JobPayload::SECRET_KEYS` is the one list of secret-looking argument names (job payloads, schedule arguments, stream events, workflow query results). Matching is a case-insensitive substring after turning `-` and spaces into `_`, so an argument named `author` is masked because it contains `auth`.

### 3. Service Layer Pattern

Services contain business logic and are called from `src/initializers/api.cr`, the API resources and the command-line tasks:
- `AccountService` raises `AccountService::Error` with the reasons joined by `", "`. A change of role or activity never goes through `AccountService#update` directly: it goes through `AccountDirectory` (the last-admin guard under a PostgreSQL advisory lock, revoking the tokens the account made, ending its sessions)
- The API depends on abstract classes (`Api::AuditLog`, `Api::TokenStore`, `Api::Directory`, `Api::Governance`, `Api::Mfa::Store`, `Api::Sso::Accounts`, `Notifications::ChannelStore`) with a memory implementation for specs and the database one in `src/services/`
- `BaseService` (`success_response`, `handle_service_error`, `execute_operation`) is extended by `EmailService`, which `src/jobs/email_job.cr` needs (`EmailService.ready?(host, username)` is the single predicate for "mail can be sent")
- Work that must not fail the request or make the caller wait (a mail) goes through `Api::Background.run`

```crystal
class AccountCredentials < Api::Credentials
  def sign_up(email : String, username : String, password : String, role : Api::Role = Api::Role::Viewer) : Nil
    AccountService.new.create(email, username, password, role)
  rescue ex : AccountService::Error
    raise Api::Invalid.new(ex.message.to_s)
  end
end
```

### 4. Redirect Endpoints

`src/endpoints/` holds the only Azu endpoints left, two redirects into the console:

```crystal
class Main::Index
  include Azu::Endpoint(Request, Response)
  get "/"

  def call : Response
    redirect to: "/ui/", status: 302
  end
end
```

`GET /` redirects to `/ui/` and `GET /accounts/new` to `/ui/signup`.

### 5. Model Pattern (CQL)

Models are **structs** (not classes) with CQL integration. Self-hosted records and the control-plane records in `src/models/control_plane/` map the database tables. `AccountRecord` validates itself (`validate`, `AccountRecord.validate_password`) and checks passwords with bcrypt:

```crystal
struct AccountRecord
  include CQL::Model(Int64)
  db_context schema: JOOBQ_DB, table: :accounts

  property id : Int64?
  property email : String
  property username : String
  property role : String = "viewer"   # AccountRecord#access gives the Api::Role
end
```

Passwords need 8+ characters (at most 72 bytes, bcrypt's limit) with upper and lower case, a digit and a special character; usernames are 3-30 letters, digits or underscores. New accounts are active, unless made by open sign-up while `JOOBQUI_REQUIRE_EMAIL_VERIFICATION` is on.

### 6. Migrations

`JoobQUI.migrate!` applies `CQL::Migration(version)` classes from `db/migrations/` (at the repository root, not under `src/`) using CQL's ledger, advisory lock and DDL transactions, with `auto_sync: false`. Shared setup is in `src/initializers/database.cr`; self-hosted mappings are in `src/db/schema.cr`, control-plane mappings in `src/db/control_plane_schema.cr`, and control-plane migrations in `db/migrations/control_plane/`. Use `schema.table`, `schema.<table>.create!`, and `schema.alter`; reserve SQL for PostgreSQL features the DSL cannot express. The application subclass only filters CQL's global registry by profile. There is no legacy ledger import, schema-repair layer or old-data backfill: recreate disposable development databases that only have the old ledger. New classes belong in `JoobQUI::Migrations` or `JoobQUI::ControlPlane::Migrations`, implement `up` and `down`, and update schema and model properties. PostgreSQL uses CQL's built-in driver. See OPERATIONS.md and `spec/db/migrations_spec.cr` for fresh installs, profile isolation, readiness, failure rollback and down/up tests.

### 7. SDK gateway and SDKs

`/api/v1/sdk/*` is the Polyglot SDK Gateway (`Resources::SdkGateway`, `src/services/api/resources/sdk_gateway.cr`; endpoints in
`src/endpoints/api/sdk_endpoints.cr`, bodies in `src/requests/api/sdk_requests.cr`). It authenticates with
`JOOBQUI_SDK_TOKEN` and offers only producer and worker calls: jobs (`SdkJobWriter`, `src/services/api/sdk_job_writer.cr`,
writes SDK jobs onto their queues or the delayed set, with sealed fields, uniqueness, lifetimes and timeouts; the schedule runner writes through it too), schedules, Pro rate limits, Pro batches
(`SdkBatches`, `src/services/api/sdk_batches.cr`), workflow starts, signals, updates and client reads (Pro), blueprints
(`SdkBlueprints`, compiled into engine definitions), and leased tasks (poll, heartbeat, complete, fail, ack) with a
sweeper that takes back expired leases and promotes delayed jobs. A leased task's in-flight copy is in
`joobqui:sdk:processing:<queue>` (`SdkGateway::PROCESSING_PREFIX`), never in `joobq:v1:processing:`, so JoobQ's recovery of
dead owners' lists never sees it (`spec/api/sdk_gateway_leases_spec.cr`). `GET /api/v1/sdk/openapi.json` (and `sdk:openapi`)
describes only these routes.

The SDKs in `sdks/` are rendered from `templates/sdks/<lang>/` by `SdkGenerator` (`src/services/sdk_generator.cr`,
`joobqui-selfhosted sdk:generate`); `templates/sdks/CONTRACT.md` is the contract they implement (running workers, jobs,
batches, workflows, the worker loop) and `script/sdk-conformance` checks it in every language. A worker runs inside the
customer's application, headless, with the application's own singletons: no SDK carries an application object, and a
handler reads the producer's request context from `ctx.context` (`ec.Meta` in Go, `ctx.context()` in Java,
`$ctx->context` in PHP, `ctx.Context` in .NET, `job.context` in Elixir).

### 8. Leader leases and several instances

Code that must run on one instance of the web process asks `Leaders.start(role, redis)` (`src/utils/lease.cr`) and checks `Leaders.leader?(role)` / `leader.leader?` before acting; `alerts` (sending notifications) and `retention` (audit purge) use it, and `Api::Retention` (dead letters) runs in every instance and takes its own short lease (`joobqui:retention:lease`, 5 minutes) for each pass and gives it back when the pass ends, so passes never overlap and the later one finds nothing left. On SIGINT or SIGTERM `src/app.cr` calls `api.stop` and `Leaders.stop_all`, which releases the leases so another instance takes over at once (a crash or kill leaves them to expire, up to 30 s). A `Lease` is `SET NX PX` with a random owner token, extended and released only by the owner; a `Leader` stops claiming leadership once its lease can have passed to someone else. State that must be shared goes in Redis with the `joobqui:` prefix (throttles, revocations, schedule state) or PostgreSQL, not in a process variable; what is deliberately per instance is listed in `OPERATIONS.md`. Shared mutable state in a process (caches, counters, memo tables) is guarded by `Sync::Mutex`.

## Coding Conventions

### Naming

| Type | Convention | Example |
|------|------------|---------|
| Module namespace | `JoobQUI` (the API is `JoobQUI::Api`) | `module JoobQUI` |
| API resources | `JoobQUI::Api::Resources::Resource` | `Resources::Queues`, `Resources::Accounts` |
| API errors | `JoobQUI::Api::Reason` | `Api::Invalid`, `Api::NotFound` |
| Redirect endpoints | `Resource::Action` | `Main::Index`, `Account::New` |
| Services | `ResourceService` or a noun for what it does | `AccountService`, `AccountDirectory`, `AccountRecovery` |
| Models | `ResourceRecord` | `AccountRecord` |
| Migrations | file `<YYYYMMDDNNNNNN>_<what>.cr`, registered under the same version | `20261023014001_add_mfa_to_accounts.cr` |
| Audit actions | `noun.verb` in lower case, with `_` inside a word | `token.create`, `user.role`, `mfa.reset`, `workflow.bulk_cancel` |
| Redis keys | `joobqui:<area>:<...>` (JoobQ's own are `joobq:`) | `joobqui:lease:alerts`, `joobqui:revoked:<sid>` |

### File Organization

- One class per file (exceptions for related small classes)
- File names match class names in snake_case
- API resources are under `src/services/api/resources/`, one file per resource

### Response Types

- **JSON API**: return `Api::Json(T)` (or `Azu::Response::Empty`) from the endpoint, with `Api::Views` records for the body
- **Downloads**: `Api::Download.new(body, content_type, filename)`; CSV cells that start with `= + - @` are defused (`Api::Csv`, `AuditCsv`)
- **Redirects**: Use `redirect to: "/path", status: 302` in a web endpoint, or `Api::Redirect.new(location, status: ...)` in an API endpoint
- **Console**: static files served by `Api::StaticUi`, not rendered by the server

### Error Handling

- API actions raise `Api::Error` subclasses; a `Redis::Error` becomes 503 `unavailable`, anything else 500 `internal_server_error` with Azu's generic message (logged with the request id; the API's config is never in the development environment, so the message is never an exception's)
- API errors carry `jq_code`/`docs_url` after `code` from `errors/codes.json` (`Api::ErrorCodes`, read at compile time): the registry is the single source, and a new API code needs an entry there (`spec/api/error_codes_spec.cr` fails otherwise; it scans the API, the licence gate, the licence client, the connector and the settings for literal codes). Code format: `JQ-\d{3}`, and `JQ-\d{3,4}` for the api/console layers: JQ-800..899 is closed (its unused numbers stay unassigned for good), so a new API or console code takes the next number from JQ-8000 (joobq 100..599, pro 600..799, sdk 900..999, later JQ-9000+). JQ-6xx and JQ-7xx belong to JoobQ Pro, whose codes come from the joobq shard since JoobQ 0.9.0 (`JoobQPro::ErrorCodes`, `lib/joobq/src/pro/error_codes.cr`): `script/errors-export --write` imports the `joobq` and `pro` layers from that shard and appends their new codes to `errors/issued.txt` (append-only, in numeric order, never hand-typed), and `spec/errors_registry_spec.cr` holds the `joobq` and `pro` layers to what the shard ships. JQ-601..605 (the Pro licence-key errors) and JQ-840 (`pro_required`) are retired entries. Pro's exception messages end with ` [JQ-xxx] https://joobq.io/errors/JQ-xxx`; the API words them without it (`Api.engine_message`, used wherever an engine or Pro message reaches an API body, an audit row or a stored value; operator log lines and the raw event data of a workflow's history, replay and archive keep the code on purpose) and carries its own `jq_code`. A code no longer raised stays in the registry with `"retired": "<version>"`, never removed, renumbered or reused (`spec/errors_registry_spec.cr`). `since` is the release of the library that first ships the code (joobq 0.7.0, pro 0.7.4, api and sdk 0.7.2); the family version is 0.8.0 for the server and the SDKs (`script/bump 0.8.0` put the server and the SDKs there; JoobQ Pro has no version of its own: `JoobQPro::VERSION` is the joobq version). Tagging covers the API stack and the licence gate only: the setup page (writes its own JSON), the probes, the static console, `JoobQGuard`'s 404 and answers of the outermost Rescuer carry no `jq_code`. A portal refusal on the Settings licence card is answered with the API code `ServerSettings::PORTAL_CODES` maps its code to (credential and signature refusals: `invalid_license_credentials`), else `license_service_unavailable`; the portal's message and `force_available` are kept
- Services raise their own error class (`AccountService::Error`, `Directory::LastAdmin`, ...) for refusals; the resource turns it into an `Api::Error`
- Log errors with `Log.error { }`, `JoobQUI.log.error { }` or, inside the API, `Api::Handler::Log`. Anything that comes from a caller and goes into a log line or an audit row goes through `Api.clean(text, max)` first (it strips control and invisible characters and cuts the length)
- A secret (password, token, code, webhook URL, key) never appears in a log, an audit row, an error message or a response, except the one answer that hands it out once

## Console Conventions

The console is in `frontend/` (see `frontend/README.md`).

- **Contract first.** `services/api/contract.ts` is everything the UI needs from a backend. `services/api/mockDriver.ts` implements all of it with synthetic data; `services/api/liveDriver.ts` maps it to HTTP. A new API call needs the contract entry, both drivers, a type in `types/`, and a line in `docs/api-contract.md`
- **Capabilities** (`GET /capabilities`) gate features: a page shows an explanation for an unsupported one, never a broken page. New server features go in `FEATURES` in `src/services/api/server.cr`; `sign_up` and `sso` ride along in the same document
- **Roles**: `useRole()` gives `role`, `canOperate`, `isAdmin`; controls that change state are disabled for viewers with a title, and admin pages (Access, Audit) show "Admins only" otherwise. The server enforces it either way
- **Stores** (`stores/`) hold state and optimistic updates; they use no Nuxt auto-imports, so Vitest tests them directly
- **Settings page**: `pages/settings.vue` shows one category at a time, chosen in `SettingsNav` (a vertical tab list, `?tab=<id>`); the catalogue lists only what the console manages (nothing read-only; process, image and portal names are in `Catalog::EXEMPT`). The console has no documentation pages: the Documentation link is `DOCS_URL` (`utils/links.ts`, https://www.joobq.io/docs/)
- **Operator documentation** is the VitePress site in `docs/site/` (gates: `script/docs-check`): `operate/` (server: `deploy/`, `scale/`, the manage pages), `workers/` (SDK workers only: no Crystal workers, no `--worker`), `licensing/` (the portal for customers: access, registering a server, managing licences and servers, Pro keys; platform-admin features stay in `docs/control-plane/`), `troubleshooting/` (one page per symptom group, `index.md` maps symptoms to pages). Console screenshots come from `docs/scripts/screenshots.mjs` (mock mode), portal ones from `docs/scripts/portal-screenshots.cjs` (the `script/dev-console` stack). A changed behaviour updates its page there; `OPERATIONS.md` is the maintainers' runbook
- **Routes**: Nuxt pages are `pages/*.vue` (overview, workflows, queues, jobs, dlq, workers, alerts, schedules, access, audit, security, settings, and the public login, signup, forgot, reset, verify); the app is served under `/ui/` (`NUXT_APP_BASE_URL=/ui/`). Public pages are listed in `utils/publicPaths.ts`
- **Modes**: `NUXT_PUBLIC_MOCK_MODE=true` (the default, `pnpm dev`) needs no backend; `false` talks to `/api/v1`
- A 401 from the API sends the user to `/login` (`plugins/api.client.ts`); an account that has to enrol a second factor is kept on `/security` (`middleware/mfa-enrol.global.ts`)

## Environment Variables

`.env.example` and the table in `README.md` list every variable with its effect; this is the short version. On the self-hosted server an admin also edits most of them on the console's Settings page (`src/services/settings/`: `catalog.cr` is the one list, with group, type, `store` file/database, `apply` live/restart): precedence is process environment (locked) > bootstrap file (connections, public URL) or the `settings` table > default. A new `ENV[...]` read must be catalogued or added to `Catalog::EXEMPT` (`spec/settings/catalog_spec.cr` fails otherwise); a setting is `Apply::Live` only if the code reads it through `Settings::Live.value` per request or message. Every `ENV[...]` read in `src/` and `config/` is in them: when you add one, add it to `.env.example`, `README.md` and here.

### Required

None for the self-hosted server: the setup page saves `DATABASE_URL` and the Redis connection and generates `SESSION_SECRET`, `JOOBQUI_SECRETS_KEY` and `JOOBQUI_PAYLOAD_KEYS` (`Bootstrap::GENERATED`) in the bootstrap file; set in the environment they skip that step and win. The control plane requires `DATABASE_URL` (and its identity and key variables, `docs/control-plane/deployment.md`).

| Variable | Description |
|----------|-------------|
| `DATABASE_URL` | PostgreSQL connection string (the database must exist; tables and migrations are applied at start) |
| `SESSION_SECRET` | Session signing secret (`openssl rand -hex 32`; self-hosted: generated by the setup page). With `CRYSTAL_ENV=production` the server refuses to start unless it is at least 32 characters and not one repeated character |

### Optional

| Variable | Default | Description |
|----------|---------|-------------|
| `HOST`, `PORT` | 0.0.0.0, 4000 | Address and port Azu binds to (`fly.toml` sets 8080) |
| `CRYSTAL_ENV` | development | `production` loads `config/joobq.production.yml` (any other value starts JoobQ with its defaults), adds HSTS, turns on the production start-up checks and requires `JOOBQUI_SECRETS_KEY` before a second factor can be enrolled |
| `REDIS_HOST`, `REDIS_PORT`, `REDIS_PASS` | localhost, 6379, none | JoobQ's Redis (override `config/joobq.production.yml`) |
| `REDIS_URL`, `REDIS_USER`, `REDIS_TLS`, `REDIS_TLS_VERIFY`, `REDIS_CA_FILE` | none, none, false, true, none | Redis URL, ACL user, TLS, certificate check (chain and host name: the host must match a DNS or IP SAN, no SNI is sent, TLS below 1.2 is refused, built by JoobQ's `RedisEndpoint`), CA file (added to the system's authorities). When a URL, a user, a database, TLS or a unix socket is given, `ConfiguredRedisStore` replaces JoobQ's store (and JoobQ's delayed-job scheduler is rebuilt on it). No Sentinel or Cluster |
| `REDIS_POOL_SIZE`, `REDIS_POOL_TIMEOUT` | the YAML file's values (200 / 2.0 in `config/joobq.production.yml`, production), else 500 / 2.0 | Connection pool; also for `ConfiguredRedisStore`, which takes the YAML values rather than a default of its own |
| `JOOBQUI_DB_POOL_SIZE`, `JOOBQUI_DB_IDLE_POOL_SIZE`, `JOOBQUI_DB_CHECKOUT_TIMEOUT` | 20 (min 2, max 500), `min(pool size, 10)`, 5.0 seconds | PostgreSQL pool. Added to `DATABASE_URL` as `max_pool_size`, `max_idle_pool_size`, `checkout_timeout` (and `initial_pool_size=0`: the first query connects, inside the boot retry) unless its query string already sets them: a value in the URL wins. crystal-db's own default is an unbounded pool |
| `JOOBQUI_BOOT_WAIT_SECONDS` | 60 (0 to 3600) | How long start-up retries the migrations and the event stream while PostgreSQL or Redis does not answer (pauses grow from 1 to 8 s); after that it prints one line naming what failed and exits 1 |
| `JOOBQUI_SIGNUP` | closed | `open`, `invite` or `closed` (anything else is `closed`) |
| `JOOBQUI_SIGNUP_POLICY` | closed | Control plane only: `open` (needs Authly and SMTP) allows `POST /auth/signup` (unverified account, no billing row, 202, verification mailed) and `/auth/accounts`; `closed` answers 403 |
| `JOOBQUI_CHECKOUT_MODE` | open | Control plane only (`Licensing::CheckoutMode`): `closed` (before launch) makes `POST /v1/licensing/checkout` answer `409 checkout_not_open` and the status list no plan (`checkout_open: false`); sign-up and the trial still work. The trial mails (start, 3 days before the end, at the end) are `LicenceNotices` kinds; the two by date come from `Licensing::TrialNotices`, swept hourly by `serve` and claimed in `billing_accounts.pro_trial_reminded_at` / `pro_trial_ended_notified_at` |
| `JOOBQUI_STRIPE_PRO_MONTHLY_PRICE`, `_PRO_YEARLY_PRICE`, `_ENTERPRISE_YEARLY_PRICE`, `_PRO_EXTRA_DEPLOYMENT_MONTHLY_PRICE`, `_PRO_EXTRA_DEPLOYMENT_YEARLY_PRICE`, `_LIVE_MODE` | none ×5, true | Control plane only: one Stripe price per plan key (`Licensing::Plan`); `Licensing::BillingConfiguration` refuses Stripe without Authly, a key mode that disagrees with `_LIVE_MODE`, an issuer other than `JOOBQUI_PUBLIC_ORIGIN`, no base price, a price used twice and an add-on price without the base price of its interval; unpriced plans answer `422 tier_not_self_serve` (`POST /v1/licensing/checkout` takes `{tier, billing}`). `StripeGateway#subscription` licenses one base item at quantity 1 plus known add-on items of the same interval (`licensed_item`); extra deployments are granted by hand with `platform:extra-deployments ORG N` (N 0 to 100 on Pro, a technical ceiling and no product cap; above it `422 invalid_extra_deployments`; `billing_accounts.extra_deployments`). The Starter, Team, Enterprise and self-hosted price variables are no longer read; migration `20261112000002` moved Starter and Team rows to Pro. `JOOBQUI_STRIPE_HOSTED_DOMAIN` (optional bare host, `BillingConfiguration.hosted_domain`) is the account's Stripe custom domain (for example `pay.joobq.io`): `StripeGateway#hosted_url` accepts Checkout and portal addresses on `checkout.stripe.com`/`billing.stripe.com` and on that host only, else `503 billing_redirect_invalid`; the licensing status carries it as `billing_domain` (`LicensingStatus`), and the console's `billingRedirect` (`frontend/console/utils/billingRedirect.ts`) follows only Stripe's two hosts and that one |
| `JOOBQUI_STRIPE_TERMS_CONSENT` | false | Control plane only (`BillingConfiguration.terms_consent?`): `true` adds `consent_collection[terms_of_service]=required` to the Checkout session (`StripeGateway#checkout`); Stripe refuses the session until the Terms URL is set in its Dashboard (owner action), so it stays off until then. Every session and subscription carries `joobqui_terms_version` (`ControlPlane::TERMS_VERSION`, the website Terms' effective date; a website test keeps them equal), and the idempotency key includes the version and the switch. Sign-up stores the acceptance in `terms_acceptances` (`ControlPlane::TermsAcceptances.record`) |
| `JOOBQUI_BILLING_GRACE_DAYS` | 7 | Control plane only, 0-30: a past_due renewal stays active this long from the unpaid period's start (`Ledger#update`) |
| `JOOBQUI_ACCOUNT_PASSWORD` | none | Password for `accounts:create` |
| `JOOBQUI_CLIENT_IP_HEADER` | none | Header a trusted proxy sets to the caller's address (`Fly-Client-IP`); used by every rate limit (the control plane's too: `ControlPlane::ClientAddress`). Production warns when unset. One address per header; `X-Forwarded-For` is read from the right (`JOOBQUI_TRUSTED_PROXIES`, `JoobQUI::ClientIp`), never its first entry |
| `JOOBQUI_TRUSTED_PROXIES` | 1 | How many proxies append to `X-Forwarded-For` (1 to 10): the caller is that many entries from the right. Used only when that is the client address header (`src/utils/client_ip.cr`; the self-hosted setting is live) |
| `JOOBQUI_PUBLIC_URL` | none | Base of mailed links and the single sign-on redirect URI |
| `JOOBQUI_REQUIRE_EMAIL_VERIFICATION` | false | Open sign-ups stay inactive until the mailed link is followed; production refuses to start with it on unless mail is ready (`SMTP_HOST`, `SMTP_USERNAME`) and `JOOBQUI_PUBLIC_URL` is set |
| `JOOBQUI_SESSION_TTL_MINUTES` | 60 | Session lifetime, 5 to 1440 (`JOOBQUI_SESSION_IDLE` is not supported and only warns) |
| `JOOBQUI_UI_DIR` | public/ui | Where the built console is served from |
| `JOOBQUI_DATA_DIR`, `JOOBQUI_BOOTSTRAP_KEY`, `JOOBQUI_SETUP` | /data, generated, on | The setup wizard's encrypted settings file (`Bootstrap::Store`, `src/services/bootstrap/`) and its key; the file also holds the licence. Unless `JOOBQUI_SETUP=off`, the self-hosted web process runs `Bootstrap::SetupServer` (setup code in the log, `/api/v1/setup*`, the console's `/setup`) when nothing is saved and neither `DATABASE_URL`/`REDIS_URL`/`REDIS_HOST` is set, or whenever it has no licence yet (then only to connect, unless `JOOBQUI_ENROLLMENT_TOKEN` connected it first), and `Process.exec`s itself when done; saved values fill only env vars that are unset. With `JOOBQUI_SETUP=off` a server without a licence refuses to start |
| `JOOBQUI_SETUP_SUGGEST_REDIS_URL`, `JOOBQUI_SETUP_SUGGEST_DATABASE_URL` | none | What the setup page prefills (`SetupServer#suggested`, `suggested` in `GET /api/v1/setup` after the code; `frontend/utils/setupPrefill.ts`): the URL without password, query or fragment, nil when the environment sets that connection. The Compose file sets `redis://redis:6379` and `postgres://joobqui@postgres:5432/joobqui` |
| `JOOBQUI_API_TOKENS` | none | Comma-separated SHA-256 hashes, each optionally `:viewer`, `:operator` (default) or `:admin` |
| `JOOBQUI_SDK_TOKEN` | none | Bearer token of the SDK gateway (`/api/v1/sdk/*`, `src/handlers/licensed_gate.cr`) for every SDK worker and producer; unset, it answers `503 sdk_token_not_configured`. Also `JOOBQUI_SDK_TOKEN_FILE` |
| `JOOBQUI_SDK_MIN_VERSION` | none | Oldest SDK the gateway serves (`X.Y.Z`, live, Settings → Security): an `X-JoobQ-SDK: <lang>/<version>` below it gets `426 sdk_too_old` (`SdkVersion.below?`); unset, invalid or no header: served |
| `JOOBQUI_LICENSE_DEV_BYPASS` | false | Self-hosted: skip licensing, only in a binary built with `-Ddev_bypass` (production refuses it). There is no licence key variable: the server connects by device code (`Bootstrap::JoobQConnect`/`DeviceSession`, `src/services/bootstrap/`: `POST /v1/licensing/device/authorize`, the admin approves the user code on the portal's `/ui/connect`, the server polls `POST /v1/licensing/device/token`; from the setup page or `joobqui-selfhosted connect`) or by enrollment token (`POST /v1/licensing/enroll`), and keeps the licence and its Ed25519 installation key (`Document#installation_key`; it signs check-ins, `Licensing::InstallationKey`) in the bootstrap store. The portal registers or reconnects the deployment only when the server collects its licence (`Ledger#connect_deployment`, `src/services/licensing/ledger_connect.cr`). Guide: `docs/how-to/get-a-licence-and-connect.md` |
| `JOOBQUI_DEPLOYMENT_NAME` | none | Self-hosted: the name the server proposes to the portal when it connects |
| `JOOBQUI_ENROLLMENT_TOKEN` (`_FILE`) | none | Self-hosted unattended installs: a portal enrollment token (`jq_enroll_…`, a secret, single use and 24 h by default, at most 10 uses / 7 days). A web process with no usable licence connects with it before anything else (`Bootstrap::Enrollment.enroll`, under a lock file in the data dir), saves licence + installation key + generated secrets, and deletes the variable from its environment. Needs `JOOBQUI_PUBLIC_URL`. Failure: exit 1 with `JOOBQUI_SETUP=off`, else the wizard shows why |
| `JOOBQUI_URL`, `JOOBQUI_JOIN_TOKEN` (`_FILE`) | none | Self-hosted `--worker` joining by token (`Bootstrap::Join`, `src/services/bootstrap/join.cr`): before the bootstrap file and `Settings::Boot` (both skipped) it fetches `GET /api/v1/worker-join/config` (`Resources::WorkerJoin`; tokens `jq_join_…` in `worker_join_tokens`, hash only, made in Settings → Workers), fills only unset env from the bundle (`Settings::Catalog.worker_names`: entries flagged `worker` plus `WORKER_EXTRA`; never `NEVER_TO_WORKERS`), runs Pro on the bundle's licence JWT (`Licensing::Settings.from_claims`) and key (`ProKeyBinding.join`, first candidate, same `refusal`), and refreshes every 60 s, acting only on 3 agreeing answers in a row (`Join::CONFIRMATIONS`; asked every 10 s while counting): Pro change in place, other change drains and `Settings::Restart.exec!` (not within 5 min of the start), 401 drains and exits 1. A worker that joins by token needs no `SESSION_SECRET`; the server never refuses a working token for the client's failures, and believes `X-Forwarded-Proto` only with `JOOBQUI_CLIENT_IP_HEADER` set |
| `JOOBQUI_PORTAL_URL` | https://app.joobq.io | Self-hosted, non-release builds only: the portal the server connects to and checks in with (a release build ignores it, as it ignores `JOOBQUI_LICENSE_PUBLIC_KEYS`/`_FILE`) |
| `JOOBQUI_ALLOW_ENV_TOKEN_ADMIN` | false | An admin env token may create tokens and change or erase users |
| `JOOBQUI_STREAM_PING_SECONDS` | 25 | Live stream session re-check (1-3600) |
| `JOOBQUI_SECRETS_KEY` | `SESSION_SECRET` | Seals channel secrets and second-factor secrets; changing it makes them unreadable |
| `JOOBQUI_PAYLOAD_KEYS` | none | `id:key` entries (first seals, all open) for JoobQ's `encrypted_property` job arguments, applied by `PayloadKeys` (`src/initializers/payload_keys.cr`). A malformed value stops any process; a worker with a queue of an encrypted job class and no key stops with a clear error, the web process warns |
| `JOOBQUI_ALLOW_PLAINTEXT_PAYLOADS` | false | Whether a worker runs an encrypted-class job stored in plain text (`JoobQ.config.allow_plaintext_payloads`); off dead-letters it |
| `JOOBQUI_PAYLOAD_KEY` | none | Same format, read when `JOOBQUI_PAYLOAD_KEYS` is unset (earlier name). With neither, JoobQ reads `JOOBQ_PAYLOAD_KEYS` / `JOOBQ_PAYLOAD_KEY` |
| `JOOBQUI_MFA_REQUIRED_ROLES`, `JOOBQUI_MFA_SSO_EXEMPT` | none, false | Roles that must enrol a second factor; single sign-on sessions exempt |
| `JOOBQUI_OIDC_ISSUER`, `_CLIENT_ID`, `_CLIENT_SECRET` | none | Single sign-on; the issuer turns it on and needs the other two and `JOOBQUI_PUBLIC_URL` |
| `JOOBQUI_OIDC_NAME`, `_SCOPES`, `_GROUPS_CLAIM`, `_ROLE_MAP`, `_ALLOWED_DOMAINS` | "Single sign-on", "openid email profile", "groups", none, none | Button label, scopes, groups claim, `group=role,*=role`, allowed email domains |
| `JOOBQUI_OIDC_AUTO_CREATE`, `_LINK_BY_EMAIL`, `_ONLY`, `_ALLOW_PRIVATE_HOSTS` | true, false, false, false | Make accounts on first sign-in; link by email (risky); passwords for admins only; development provider |
| `JOOBQUI_ALERT_NOTIFICATIONS`, `JOOBQUI_ALLOW_PRIVATE_WEBHOOKS` | on, false | Stop this instance sending alerts (`off`); allow http/internal webhooks (development) |
| `JOOBQUI_SIEM_URL`, `JOOBQUI_SIEM_TOKEN` | none | Enterprise only: https address the audit log is streamed to (NDJSON, at least once) and its bearer token; settings group Audit streaming. Streamed by `Siem::Runner` (`src/services/api/siem*.cr`, started by `Server#start_siem`) in the instance that holds the Redis lease `siem`; cursor `joobqui:siem:cursor`, stats `joobqui:siem:stats`; see OPERATIONS.md |
| `JOOBQUI_SIEM_MAX_BACKLOG` | 100000 | Most unsent events kept (1000 to 10 million, restart); the oldest above it are dropped and counted in `joobqui:siem:dropped` |
| `JOOBQUI_AUDIT_RETENTION_DAYS` | 365 | Audit events kept |
| `JOOBQUI_DLQ_RETENTION_DAYS`, `JOOBQUI_WORKFLOW_RETENTION_DAYS`, `JOOBQUI_RETENTION_BATCH`, `JOOBQUI_RETENTION_INTERVAL_MINUTES` | kept for ever, kept for ever, 500, 60 | Dead-letter and finished-workflow expiry (workflow deletion cannot be undone) and their pacing |
| `JOOBQUI_POLL_PEEK` | on | `off`: SDK long polls no longer peek the client socket (`ClientPresence`) before claiming after a wait |
| `JOOBQUI_WORKFLOW_SCHEDULER` | false | `true`: the web process runs the engine's scheduler, so workflow schedules fire without a JoobQ Pro `Worker` |
| `JOOBQUI_WORKFLOW_ATTRIBUTES` | none | `name:type,...` search attributes registered at start (keyword, int, float, bool, time) |
| `LOG_LEVEL` | INFO (control plane: warn) | Logging level, via `Log.setup_from_env` in JoobQ; `joobqui-control-plane serve` reads it with a `warn` default |
| `JOOBQUI_REQUEST_LOG`, `JOOBQUI_SLOW_REQUEST_MS` | warn, 2000 | Control plane request log (`ControlPlane::RequestLog`): `info` every request, `warn` 4xx except 404 and slow ones plus 5xx, `error` 5xx only, `off` |
| `SMTP_HOST`, `SMTP_PORT`, `SMTP_USERNAME`, `SMTP_PASSWORD`, `SMTP_FROM`, `SMTP_FROM_NAME` | smtp.example.com, 587, "", "", the SMTP user when it is an address, else `noreply@<SMTP host>`, JoobQ | Mail (`EmailService`); `EmailService.ready?(host, username)` is the one test for "can mail be sent" (a real host and a user name), used by the sender and the start-up checks; STARTTLS only |
| `JOOBQUI_MAIL_POSTAL_ADDRESS` | none | Control plane only: the postal address named in the footer of every Portal mail (account mails, licence and trial notices; commercial mail must carry one). One line, control characters turned into spaces, at most 200 characters (`RecoveryMail.postal_address`); empty: no address line. Set it to the address the website prints (`postalAddress` in `website/src/legal/legal-config.mjs`) |
| `JOOBQ_ENV` | | `test` lets the specs run (they flush Redis) |
| `JOOBQ_CONFIG_FILE` | | Read by JoobQ: another YAML file |
| `CRYSTAL_WORKERS` | | Crystal runtime worker threads; CI runs the specs with 1 (`CI_SPECS_WORKERS=4 script/ci-specs` for 4) |
| `JOOBQUI_WORKFLOW_ARCHIVE_DIR` | none | Directory for the workflow archive: retention writes each finished run there before deleting it (a run that cannot be archived stays in Redis); the start stops if it is not writable |
| `JOOBQUI_WORKFLOW_ARCHIVE_MAX_RUNS`, `JOOBQUI_WORKFLOW_ARCHIVE_MAX_BYTES` | 50000, 16777216 | Archived runs kept; the largest run archived (JSON bytes) |
| `JOOBQUI_WORKFLOW_ARCHIVE_REDACT` | true | Mask secrets in archived events and keep no payloads in the stored state (then the archive cannot be replayed); `false` keeps payloads |
| `JOOBQ_PRO_BUILD_ID` | | Build id of a JoobQ Pro workflow worker (read by the worker): runs are pinned to its set when they start |
| `JOOBQ_PRO_LICENSE` / `JOOBQ_PRO_LICENSE_FILE` | | A JoobQ Pro key, or the file that holds one. JoobQ does not read them: from 0.9.0 JoobQ Pro has no licence check. The self-hosted server reads them for two things only: the legacy trial mode (a server that never connected to the portal starts on its organization's trial key, `Licensing::Settings.trial`), and as a candidate for the key it passes on to `--worker` processes built before 0.9.0 (`Licensing::ProKeyBinding`; the key the portal delivers at a check-in, kept in Redis under `joobqui:license:pro_token:<client_id>`, comes before them). A connected server on 0.9.0 or later needs neither |
| `JOOBQ_PRO_LICENSE_SIGNING_KEY` / `_FILE` | | Control plane only: Ed25519 PKCS#8 private key (PEM) the portal signs Pro entitlement tokens (EdDSA) with. Absent ⇒ no Pro token issued; invalid ⇒ refused, never minted. Never commit it. The portal still issues a Pro key at each licence check-in; only servers and `--worker` processes built before 0.9.0 use it |
| `JOOBQ_PRO_LICENSE_SIGNING_KID` | `joobq-pro-prod-1` | Control plane only: the `kid` of the Pro signing key's public half (embedded in `Licensing::ProTrustedKeys`, and in the joobq_pro 0.8 shard of builds before 0.9.0) |
| `JOOBQ_PRO_PUBLIC_KEYS` | baked | JSON `{kid => base64url}` overriding the embedded Ed25519 Pro verification keys; development/test/CI builds only (a `--release` build ignores it, as it ignores `JOOBQUI_LICENSE_PUBLIC_KEYS`/`_FILE`). The server uses them only to verify the Pro keys it stores and passes on (`ProKeyBinding`, the legacy trial mode); JoobQ Pro itself checks no key. `script/dev-console` generates its own Pro signing key (`secrets/local-development/pro_signing.pem`, kid `joobq-pro-local`) for the local portal and sets this variable so the local server can verify the keys that portal signs |
| `JOOBQUI_PRO_KEY_TTL_DAYS` | 8 | Control plane only: platform-wide default Pro key lifetime (days, 1–3650; default = 7-day grace + 1). Per-customer override `pro_key_ttl_days` is platform-admin only (CLI `platform:pro-key-ttl ORG DAYS`); a paid key's `exp` = issue + TTL, capped at `paid_until` + grace |
| `JOOBQUI_INSTANCE_LIMIT_ENFORCE` | true | Control plane only: withholds the Pro key (used only by servers built before 0.9.0) from an instance above its licence's instance limit (`Tier#default_max_instances`: pro 2, enterprise 0 = unlimited; `billing_accounts.max_instances`, CLI `platform:instance-limit`). `false`: it is only flagged (`anomaly_flags`) and mailed (`LicenceNotices`, daily) |

Also read: `USER`/`LOGNAME` (the actor of a command-line task), `FLY_APP_NAME` (a start-up warning only). Nothing reads `STRIPE_*`, `BETA_*` or the pricing variables any more. If you set Stripe secrets on Fly, `fly secrets unset` removes them.

## Common Pitfalls

0. **Do not keep a struct endpoint in a field typed as `Azu::Routable`** (for example on a `record`): the process segfaults at start. The API registers endpoint instances on its router. `/api/v1` is served by a private Azu router (`method_not_allowed` on, method override and HEAD wrapping off), and `spec/golden/` pins the API's answers

1. **Always use `struct` for CQL models**, not `class`
2. **Include full module path** when referencing other modules
3. **Request body keys must match what the console sends** (`req.string("email")` ...); check `frontend/services/api/liveDriver.ts` and `frontend/types/`
4. **Keep the contract in sync**: `frontend/docs/api-contract.md`, `contract.ts` and both drivers change together with the API
5. **Middleware order matters** in `src/handlers/stack.cr` - Rescuer first; the static console before the session handlers; the session loaded before `Authentication` looks at it
6. **Route params are already decoded** by Azu's router; do not decode them again
7. **Shared mutable state needs a lock**: use `Sync::Mutex` (not `Mutex`) as `Api::LoginThrottle` does, and `Time.instant` for durations (`CI_SPECS_WORKERS=4 script/ci-specs` runs the specs with four threads to catch races; CI runs them with one)
8. **Generic `HTTP::Handler` subclasses must be wrapped in a concrete class** (see `src/handlers/session_handlers.cr`): the generic `Session::AuthenticationHandler(T)` in the chain crashes with SIGTRAP on the first request
9. **Do not name an exception property `status`**: Azu's error logger treats it as an HTTP error (`Api::Error` uses `http_status`)
10. **`crystal spec` flushes Redis**: run it only with `JOOBQ_ENV=test` against a throwaway Redis and database, one run per Redis: `ApiSpec.reset` holds the key `joobqui:spec:run` for its run, and a second run on the same Redis stops (exit 2) instead of flushing under the first
11. **Sign-up is closed by default**: a new deployment has no way in until an account is made with `bin/joobqui-selfhosted accounts:create` or `JOOBQUI_SIGNUP` is opened
12. **Public paths** are in `SESSION_WHITELIST_REGEX` (`src/joobqui.cr`): `/`, `/accounts/new`, `/joobq/health/check*` (the only `/joobq` path served; `JoobQGuard` answers 404 to the rest), `/healthz` and `/readyz` (`Handlers::Probes`, answered after the security headers and before the licence gate), `/metrics`, `/api/v1/*`, `/ui/*`. Anything else sends a signed-out visitor to `/ui/login`. `/metrics` and `/api/v1` check credentials themselves
13. **A new route's role is operator unless it is a `get`**: say `require_role` when that is not what you mean, and give it a `summary`, or the OpenAPI spec fails
14. **A state change that is not audited is a bug**: use `req.audit`, and `critical: true` for access-changing actions; never log a secret
15. **A change to an existing table needs a CQL migration** in `db/migrations/`, plus the corresponding schema and model updates
16. **`JOOBQUI_SECRETS_KEY` changes break stored secrets**: the bindings `"mfa:<account id>"` and `"<channel id>:<column>"` passed to `SecretBox#seal` are part of the stored value, so do not change them
17. **Redis keys written by this app start with `joobqui:`**: a key without the prefix may collide with JoobQ's
18. **Workflow routes wrap engine calls in `Resources::EngineErrors.translate`**: it turns `AttributeError`/`ScheduleError` into 422 (409 for "already exists" and "already registered as"), `WorkflowNotFound`/`ScheduleNotFound` into 404. Workflow schedules are `/workflow-schedules` (engine) and have nothing to do with `/schedules` (JoobQ cron); a workflow schedule fires only in a process running the engine's scheduler (a JoobQ Pro `Worker`, or this server with `JOOBQUI_WORKFLOW_SCHEDULER=true`)
19. **Attribute values and update payloads are masked by key** (`JobPayload.redact`); a name that looks secret (`JobPayload.secret_key?`) cannot be searched, and audit rows for attributes and updates hold names and ids, never values or inputs. `WorkflowPresenter#attributes`/`#outcome` are the one place that masks them
20. **The `continued_as_new` status is a finished run**: `terminate`, `cancel` and `redrive` refuse it (409 naming the successor); the run to act on is `Client#current_run`. Retention is the engine's `Client#prune` (it keeps the run a workflow schedule follows)
21. **Worker build ids move work, so they are admin**: promote, retire and re-pin (`Resources::WorkflowBuilds`) are admin; a re-pin is the operator's claim that the target build can carry the run's history, which the engine does not check. Starting one run on a chosen build (`POST /workflows` with `build`) is operator. A `build_pinned` event is unreadable to processes from before build ids: upgrade every process before the first promote or re-pin. The `build` query goes through `Client#query` (it asks Redis about workers), not `Query.run`
22. **Archive reads are heavy and payload-bearing**: `Resources::WorkflowArchiveRoutes` holds a `Gate` (at most 2 reads/replays), a per-client throttle, a page cap (events by count and about 2 MB, one event's data cut at 128 KiB) and always shows the final state without payloads. The archive's own hooks (`Api::WorkflowArchive`, redacting by default) apply at write time; `JobPayload.redact` applies again at read time, whatever the archive holds. A redacted archive cannot be replayed (`409 archive_redacted`). The archive directory is local to the instance that runs retention
23. **Scope cancellation is audited with masked text**: `Resources::WorkflowScopes` masks and cuts the reason (`JobPayload.redact_text`, `Api.clean`) before it reaches the engine's history, the audit row or the detail; a `non_cancellable` scope is refused (`422 scope_not_cancellable`) before the engine is asked
24. **Do not call `validate :field` twice on the same field (`Schema::Validation`)**: `SCHEMA_VALIDATIONS[attribute] = options` overwrites previous predicates for that field; combine all predicates for a field into a single `validate :field, ...` call
25. **Custom `Authly::AuthorizableClient` classes must implement `allowed_grant_type?`**: `Authly::ResponseType`, `AuthorizationHandler`, and grant strategies call `Authly.clients.allowed_grant_type?(client_id, grant_type)`
26. **`Session::ClusteredRedisStore.new` requires explicit `config: Session.config.cluster`**: its default `ClusterConfig.new` has `enabled: false`, which skips starting the Redis Pub/Sub invalidation fiber
27. **CQL `save!` vs `update!` and `select_rows`**: `record.update!(**attrs)` writes directly to the DB without running validations, callbacks, or optimistic locking (use `record.save!` when needed); partial column queries (`Model.select(:id, :name)`) must call `.select_rows` (returning `Model::Row`) rather than `.all` when non-nil struct fields are omitted; `schema.table` columns default to `null: false` whereas `schema.alter` `add_column` defaults to `null: true`
28. **Shutdown order (`JoobQPro.shutdown` before `JoobQ.shutdown`)**: always stop `JoobQPro` before `JoobQ` (`src/initializers/shutdown.cr`) so workflow workers resign the scheduler leader lease and stop dispatching activities before queues drain
29. **Cooperative fiber timeouts (`JoobQ::Timeout`)**: timed-out job fibers continue running in the background after `JobTimeoutError` is raised; use `ctx.dedupe_key` to keep external side effects idempotent
30. **Edit `templates/sdks/**`, never `sdks/`**: `sdks/` is generated by `sdk:generate`, and the SDK conformance workflow (run on request) regenerates it and fails on any difference (`git diff --exit-code sdks/`). Run it twice: the second run must change nothing
31. **A Pro batch's callbacks are written only by the `RECORD` script** (`SdkBatches`): it counts an outcome and, in the same step, marks a due callback fired and pushes it onto its queue. Do not enqueue a callback from Crystal code, or it can be lost or written twice
32. **The gateway's Lua scripts need a single Redis**: the task claim, the batch counting and the callbacks touch keys of different queues in one script, so Redis Cluster is not supported (neither is Sentinel)
33. **JoobQ reads its configuration as soon as the shard is required** (a class variable touches `JoobQ.config`), and `src/self_hosted.cr` requires it before it applies the bootstrap file: `src/initializers/joobq.cr` resets the configuration and reads it again, or a Redis host and port saved by the setup page are never used (`spec/support/redis_boot_smoke.cr`, run by the boot-smoke group). Settings that reach the environment late must be read after that point, never from a class variable or constant initialized at load
34. **A subscription connection takes no command timeout**: `Api::Server.subscription` for `PSUBSCRIBE` (the SDK gateway's listener), `Api::Server.connect` (a timeout that outlasts `XREAD BLOCK`) only for blocking reads that end by themselves. With a timeout a quiet subscription ends when it expires
35. **The generated secrets are made in two places**: the setup page's **Save and start**, and `Bootstrap.complete_secrets` at the start of a web process that has a saved licence and no `SESSION_SECRET` (connected, then restarted before **Save and start** with the connections in the environment). It generates nothing once `SESSION_SECRET` exists
36. **JoobQ Pro has no licence check** (JoobQ 0.9.0 and later: it is part of the `joobq` shard, `require "joobq/pro"`): workflows, batches, rate limits, unique-job modes, latency percentiles and alerts are always available on a running server, and nothing answers `402 pro_required` (`JoobQUI::Pro` is only `start_metrics` and the `Pro::Metrics` middleware). `GET /capabilities` keeps `pro` (always true) and `pro_lapsed` (always false) for consoles and SDKs built earlier. The Pro key the portal still issues at each check-in is verified, stored and passed on in the worker-join bundle (`Licensing::ProKeyBinding.current`) for `--worker` processes built before 0.9.0; nothing in a 0.9.0 process uses it. The portal licence gate (`LicensedGate`) is separate: when the licence is not eligible it answers `402 paid_license_required` on the console's `/api/v1` routes, but not on the SDK gateway (`/api/v1/sdk/*` is authenticated by its token and passed on before the eligibility check), so workers keep running

## Middleware Stack

The application uses this middleware order (defined in `src/handlers/stack.cr`, started from `src/app.cr`):

1. `Handler::Rescuer` - Exception handling (first to catch all errors)
2. `Handler::Logger` - Request logging
3. `Handlers::SecurityHeaders` - Security headers (CSP, HSTS in production, ...)
3a. `Handlers::Probes` - `/healthz` (liveness) and `/readyz` (Redis, PostgreSQL, migrations), before the licence gate
4. `Api::StaticUi` - The built console under `/ui/`
5. `Handlers::SessionManager` - Loads the session and writes its cookies only when they change
6. `Handlers::Authentication` - Sends signed-out visitors of non-whitelisted paths to `/ui/login`
7. `Api::Metrics::Handler` (`api.metrics`) - `GET /metrics`, Prometheus text, viewer or above
8. `Api::Handler` (`api.handler`) - The `/api/v1` API (JSON, WebSocket stream). It runs one chain, built by `App#dispatcher`: Azu's app scope first (the clock and the response event the metrics count), then request id, `AuditRecorder` (records state-changing calls after the answer), the error envelope (`Api::Rescuer`), Azu's authentication stage (401 before routing, so a stranger learns nothing about unrouted paths), and last Azu's router (404/405, role, second-factor enrolment, CSRF header) and the endpoint
9. `Handlers::JoobQGuard` - Answers `404` (`not_found`) to everything under `/joobq` except `GET` and `HEAD /joobq/health/check`: JoobQ's own REST endpoints bypassed the audit, the account-standing check and the redaction of `/api/v1`, and the console does not use them
10. `JoobQ::APIHandler` - Only reached by that health check, which is public (Fly checks it); every other `/joobq/*` request stopped at 9

Requests that none of these answer reach the Azu router, which has only the two redirects; an error there is rendered from `public/templates/error.html` for callers that accept HTML.

## Key Dependencies

| Shard | Purpose |
|-------|---------|
| azu | Web framework |
| cql | ORM/Database queries |
| session | Session management |
| joobq | Job queue library; includes JoobQ Pro (`require "joobq/pro"`): workflows, batches, rate limits, metrics and alerting |
| pg | PostgreSQL driver |

The Redis client, `crinja` and `cron_parser` are in `shard.lock` as dependencies of these. Azu loads Crinja for exactly one page: `public/templates/error.html`, which it renders for errors when the caller accepts HTML (`src/joobqui.cr` sets `c.templates.path = "public/templates"`, relative to the working directory). The app has no other templates.

## Token Optimization & Cloud Execution Protocol

Cloud containers are ephemeral: `.claude/hooks/cloud-bootstrap.sh` (the `SessionStart` hook) installs what is missing each session. All versions are pinned; change a version in one place (the script, `.mcp.json`) and verify it before committing.

| Tool | Where | Use it for |
|------|-------|------------|
| RTK (`rtk` v1.1.0, `~/.local/bin`, checksum-verified) | `PreToolUse` Bash hook `.claude/hooks/pretooluse-bash.sh` → `rtk-rewrite.sh` | Compact output of `git status/diff/log`, `crystal spec`, `pnpm test`, linters and compilers. Rewriting is automatic; call `rtk read`, `rtk grep`, `rtk find` yourself (the hook sees only Bash, not Read/Grep/Glob) |
| `context-mode` (`npx -y context-mode@1.0.169`) | `.mcp.json` | Big logs, test output, long files, web pages: `ctx_execute` / `ctx_index` + `ctx_search`, print only the answer instead of a raw dump. 2.x needs its Claude Code plugin; keep 1.0.169 until that is set up |
| `code-review-graph` (`uvx code-review-graph@2.3.9 serve`) | `.mcp.json`, index in `.code-review-graph/` (ignored) | Callers, blast radius and review context. It parses the frontend (TypeScript/Vue), `sdks/`, `examples/` and scripts; it has **no Crystal parser**, so for `src/**/*.cr` use `rg -n` |
| `headroom` (`uvx --from 'headroom-ai[mcp]==0.42.0' headroom mcp serve`) | `.mcp.json`, telemetry off | `headroom_compress` large JSON, stack traces and logs before reading them; `headroom_retrieve` to get the original back |
| caveman | `.claude/skills/caveman/SKILL.md` | Terse chat replies (answer first, no ceremony) when the user asks for it or for long sessions. Its own exceptions hold: code, commits, docs, PRs, security warnings and questions to the user stay in full prose |

**Native fallbacks.** Until a tool answers (first session, offline, an MCP still starting), use the shell and never wait on it:
- `git status -sb`, `git diff --stat` before `git diff -- <path>`, `git log --oneline -n 20`
- `rg -n '<pattern>' <dir>` (or `grep -rn`) instead of reading whole trees; `sed -n 'X,Yp' <file>` or `head`/`tail` for slices of a large file
- `crystal spec <one file>` and `... 2>&1 | tail -n 40` for long runs; `wc -l` before opening a file of unknown size

Check what is active with `rtk --version`, `rtk gain` (savings) and `/mcp`. The bootstrap logs to `~/.cache/claude-cloud-bootstrap.log`.
