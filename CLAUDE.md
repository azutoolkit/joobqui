# JoobQUI - Claude Code Configuration

## Project Overview

JoobQUI is an operator console for JoobQ background job queues and joobq-pro workflows, built with Crystal and the Azu web framework. The service exposes a JSON + WebSocket API at `/api/v1` and serves the only user interface, a Nuxt console (`frontend/`), as static files under `/ui/`. The old server-rendered HTML app (Crinja page templates, Page/Response classes, one endpoint per page, repositories) has been removed from `src/`; the one template left is Azu's error page, `public/templates/error.html`.

### Tech Stack

| Component | Technology |
|-----------|------------|
| Language | Crystal 1.22.1 (`.tool-versions`; the Dockerfile and CI use 1.22.0; `shard.yml` allows >= 1.14.0) |
| Framework | Azu (NOT Kemal or Lucky) |
| ORM | CQL (Crystal Query Language), for the `accounts` table only |
| Database | PostgreSQL (accounts) |
| Cache/Queue | Redis (JoobQ data, live event stream, session revocations) |
| Console | Nuxt 4 / Vue 3 / Pinia / Tailwind in `frontend/`, built with `nuxt generate` |
| Session | azutoolkit/session library (cookie store: encrypted and signed) |

## Essential Commands

```bash
# Install dependencies (azutoolkit/joobq-pro is private: you need read access)
shards install

# Build (shards build joobqui for the server alone)
shards build

# Format code (CI runs: crystal tool format --check src spec)
crystal tool format

# Run tests: they FLUSH the Redis they use. Only against a throwaway Redis and database:
JOOBQ_ENV=test REDIS_HOST=localhost REDIS_PORT=6391 \
  DATABASE_URL=postgres://postgres@localhost:5432/joobqui_test SESSION_SECRET=spec-only-secret-0123456789abcdef0123456789abcdef \
  crystal spec

# Build the console (served by the app from JOOBQUI_UI_DIR, default public/ui)
(cd frontend && pnpm install && NUXT_APP_BASE_URL=/ui/ NUXT_PUBLIC_MOCK_MODE=false pnpm generate)

# Run application (from the repository root; DATABASE_URL and SESSION_SECRET are required)
DATABASE_URL=postgres://localhost:5432/joobqui_dev SESSION_SECRET=$(openssl rand -hex 32) \
  HOST=127.0.0.1 PORT=8080 JOOBQUI_UI_DIR=frontend/.output/public ./bin/joobqui

# Command-line tasks run instead of the server (same environment); sign-up in the console is closed by default
./bin/joobqui accounts:create EMAIL USERNAME   # password from JOOBQUI_ACCOUNT_PASSWORD, or asked for twice
./bin/joobqui invites:create [DAYS]            # a one-use sign-up invite code, 1 to 365 days (default 7), for JOOBQUI_SIGNUP=invite
# Any first argument shaped like task:name that is not one of these is refused (usage, exit 1) instead of starting the server

# End to end run of the whole stack under a real browser (see frontend/docs/e2e.md)
script/e2e

# Console checks (in frontend/)
pnpm typecheck && pnpm test && pnpm build && pnpm test:e2e

# Docker build (needs a token that can read joobq-pro, as a BuildKit secret)
docker build --secret id=github_token,env=GITHUB_TOKEN -t joobqui .

# Deploy to Fly.io
fly deploy --build-secret github_token="$GITHUB_TOKEN"
```

## Directory Structure

```
src/
├── app.cr              # Entry point - builds the schema, runs a command-line task (cli.cr) or starts the server with the handler stack
├── cli.cr              # Tasks: accounts:create, invites:create
├── joobqui.cr          # Main module - includes Azu, SESSION_WHITELIST_REGEX
├── api.cr, api/        # The /api/v1 server (see "API Resource Pattern")
│   ├── server.cr       # Wires resources, handler, live stream and samplers
│   ├── handler.cr      # HTTP::Handler: routing, authentication, CSRF guard, error envelope
│   ├── http.cr         # Request, Response, Router
│   ├── auth.cr         # Principal, Authenticator(s), BearerTokens, Credentials
│   ├── signup.cr       # SignUp policy (JOOBQUI_SIGNUP) and one-use Invites
│   ├── static_ui.cr    # Serves the built console under /ui/
│   ├── stream.cr       # WebSocket live stream (GET /api/v1/stream)
│   ├── resources/      # One class per resource: accounts, session, queues, dead_letters, workers, workflows, telemetry, capabilities
│   └── ...             # errors, views, pagination, login_throttle, telemetry, latency_sampler, queue_catalog
├── config/             # Configuration files
│   ├── api.cr          # AccountCredentials, API authenticators, Api::Server construction
│   ├── database.cr     # CQL schema definition (JOOBQ_DB): the accounts table
│   ├── sessions.cr     # Session configuration
│   └── joobq.cr        # JoobQ integration (loads config/joobq.production.yml)
├── endpoints/          # Azu endpoints: only the redirects GET / -> /ui/ and GET /accounts/new -> /ui/signup
├── handlers/           # stack.cr (the pipeline), session_handlers.cr, security_headers_handler.cr
├── services/           # AccountService, SessionsService, BaseService, EmailService
├── models/             # CQL model (struct): AccountRecord; UserSession
├── utils/              # SessionRevocations
├── workflows/          # smoke_test.cr: the workflow the API can start
├── demo/, demo_worker.cr  # Demo workflows and a worker for them (not in the Docker image)
frontend/               # The Nuxt console (pages, components, stores, services/api, docs/)
config/                 # JoobQ YAML configuration (joobq.production.yml)
jobs/                   # Job definitions (JoobQ::Job) behind the email, fail and test queues
script/e2e              # End to end run against the real stack
spec/                   # Crystal specs (spec/api, spec/handlers, spec/services)
public/                 # templates/error.html (Azu's error page); build-config.js and fonts/ are leftovers that nothing references; the Dockerfile adds public/ui (the built console)
```

## Architecture Patterns

### 1. API Resource Pattern

Resources live in `src/api/resources/`. Each is a plain class whose `routes(router)` method registers actions on the `Api::Router`; `Api::Server#initialize` (`src/api/server.cr`) creates every resource and calls `routes`.

- Actions are blocks taking `Api::Request` and returning `Api::Response` (`Response.ok(data)`, `Response.created(data)`, `Response.no_content`)
- Route parameters: `req.params["name"]` (already URL-decoded); query: `req.int`, `req.text`; JSON body: `req.string`, `req.optional_string`, `req.object`
- Wire shapes are `JSON::Serializable` records in `Api::Views` (mirroring `frontend/types/`), null fields emitted
- Failures: raise a subclass of `Api::Error` (`Invalid` 422, `NotFound`, `Conflict`, `Forbidden`, `TooManyRequests`, ...). The handler turns it into `{ "error": { "code", "message", "details", "request_id" } }`
- Every route needs authentication, except those listed in `Api::Handler::PUBLIC` (`GET /capabilities`, `POST /session`, `POST /accounts`; the last is further limited by the sign-up policy, see "Credentials Pattern")
- Cookie sessions must send `X-Requested-With: joobqui` on state-changing requests; bearer tokens (`JOOBQUI_API_TOKENS`) are exempt

```crystal
module JoobQUI::Api::Resources
  class Workers
    def initialize(@workers : -> Array(JoobQ::WorkerInfo))
    end

    def routes(router : Router) : Nil
      router.get("/workers") { |_| Response.ok(Views::Items(JoobQ::WorkerInfo).new(@workers.call)) }
    end
  end
end
```

A new or changed call must also be added to `frontend/docs/api-contract.md` and to the console's drivers (see "Console Conventions").

### 2. Credentials Pattern

`Api::Credentials` (`src/api/auth.cr`) is how the API signs users in, out, and up: `sign_in`, `sign_out` and `sign_up`. `AccountCredentials` (`src/config/api.cr`) implements it on top of `SessionsService` and `AccountService`; `sign_up` turns `AccountService::Error` into `Api::Invalid` (a 422 whose `message` carries the reasons). `NoCredentials` is the default: no password login, and `sign_up` raises `Forbidden` (`sign_up_disabled`). Sign-in is by email (`POST /api/v1/session` takes `{user, password}`, `user` being the email); emails are stored trimmed and lower-cased.

Who may call `POST /api/v1/accounts` is the `Api::SignUp` policy (`src/api/signup.cr`), read from `JOOBQUI_SIGNUP` when `Api::Server` is built: `closed` (the default; an unknown value also means closed) answers `403 sign_up_closed`; `invite` needs a one-use `invite` code in the body (`403 invite_required`; `Api::Invites` keeps a SHA-256 hash of each code in Redis under `joobqui:invites:` with an expiry, claims it atomically, and, if the sign-up is then refused, gives the code back with the lifetime it had left); `open` lets anyone in. Under `open` and `invite` each client is limited to 10 attempts per 10 minutes, checked and recorded in one step (`LoginThrottle#attempt`); behind a reverse proxy set `JOOBQUI_CLIENT_IP_HEADER` or every visitor counts as one client (`Api::Request#client`). `GET /capabilities` reports it as `sign_up`, and the console shows its sign-up link and form accordingly. `bin/joobqui accounts:create` goes straight to `AccountService` and ignores the policy.

### 3. Service Layer Pattern

Services contain business logic and are called from `src/config/api.cr` and the API resources:
- `AccountService` raises `AccountService::Error` with the reasons joined by `", "`; `SessionsService#create` returns `true`/`false`
- `BaseService` (`success_response`, `failure_response`, `handle_service_error`, `execute_operation`) is extended by `EmailService`, which `jobs/email_job.cr` needs

```crystal
class AccountCredentials < Api::Credentials
  def sign_up(email : String, username : String, password : String) : Nil
    AccountService.new.create(email, username, password)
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

Models are **structs** (not classes) with CQL integration. `AccountRecord` is the only one; it validates itself (`validate`, `AccountRecord.validate_password`) and checks passwords with bcrypt:

```crystal
struct AccountRecord
  include CQL::Model(Int64)
  db_context schema: JOOBQ_DB, table: :accounts

  property id : Int64?
  property email : String
  property username : String
end
```

Passwords need 8+ characters (at most 72 bytes, bcrypt's limit) with upper and lower case, a digit and a special character; usernames are 3-30 letters, digits or underscores. New accounts are active.

## Coding Conventions

### Naming

| Type | Convention | Example |
|------|------------|---------|
| Module namespace | `JoobQUI` (the API is `JoobQUI::Api`) | `module JoobQUI` |
| API resources | `JoobQUI::Api::Resources::Resource` | `Resources::Queues`, `Resources::Accounts` |
| API errors | `JoobQUI::Api::Reason` | `Api::Invalid`, `Api::NotFound` |
| Redirect endpoints | `Resource::Action` | `Main::Index`, `Account::New` |
| Services | `ResourceService` | `AccountService`, `SessionsService` |
| Models | `ResourceRecord` | `AccountRecord` |

### File Organization

- One class per file (exceptions for related small classes)
- File names match class names in snake_case
- API resources are under `src/api/resources/`, one file per resource

### Response Types

- **JSON API**: return `Api::Response` from the action, with `Api::Views` records for the body
- **Redirects**: Use `redirect to: "/path", status: 302` in an Azu endpoint
- **Console**: static files served by `Api::StaticUi`, not rendered by the server

### Error Handling

- API actions raise `Api::Error` subclasses; a `Redis::Error` becomes 503 `unavailable`, anything else 500 `internal_error` (logged with the request id)
- Services raise their own error class (`AccountService::Error`) for refusals
- Log errors with `Log.error { }`, `JoobQUI.log.error { }` or, inside the API, `Api::Handler::Log`

## Console Conventions

The console is in `frontend/` (see `frontend/README.md`).

- **Contract first.** `services/api/contract.ts` is everything the UI needs from a backend. `services/api/mockDriver.ts` implements all of it with synthetic data; `services/api/liveDriver.ts` maps it to HTTP. A new API call needs the contract entry, both drivers, a type in `types/`, and a line in `docs/api-contract.md`
- **Capabilities** (`GET /capabilities`) gate features: a page shows an explanation for an unsupported one, never a broken page. New server features go in `FEATURES` in `src/api/server.cr`
- **Stores** (`stores/`) hold state and optimistic updates; they use no Nuxt auto-imports, so Vitest tests them directly
- **Routes**: Nuxt pages are `pages/*.vue` (overview, workflows, queues, dlq, workers, settings, login, signup); the app is served under `/ui/` (`NUXT_APP_BASE_URL=/ui/`)
- **Modes**: `NUXT_PUBLIC_MOCK_MODE=true` (the default, `pnpm dev`) needs no backend; `false` talks to `/api/v1`
- A 401 from the API sends the user to `/login` (`plugins/api.client.ts`)

## Environment Variables

### Required

| Variable | Description |
|----------|-------------|
| `DATABASE_URL` | PostgreSQL connection string (the database must exist; the `accounts` table is created at start) |
| `SESSION_SECRET` | Session signing secret (a long random string, e.g. `openssl rand -hex 32`) |

### Optional

| Variable | Default | Description |
|----------|---------|-------------|
| `HOST` | 0.0.0.0 | Address Azu binds to (`127.0.0.1` for local only) |
| `PORT` | 4000 | HTTP server port (Azu's default; `fly.toml` sets 8080) |
| `CRYSTAL_ENV` | development | Environment name: `production` loads `config/joobq.production.yml` (any other value starts JoobQ with its defaults) and adds HSTS |
| `REDIS_HOST` | localhost | Redis host (overrides `config/joobq.production.yml`) |
| `REDIS_PORT` | 6379 | Redis port (overrides the file) |
| `REDIS_PASS` | none | Redis password; not in the YAML file. The live stream's own connection reads only `REDIS_HOST`, `REDIS_PORT` and this |
| `REDIS_POOL_SIZE` | 200 (YAML, production), else 500 | Connection pool size (overrides the file) |
| `REDIS_POOL_TIMEOUT` | 2.0 | Pool timeout in seconds (overrides the file) |
| `JOOBQUI_SIGNUP` | closed | Who may sign up through the API: `open`, `invite` or `closed` (anything else is read as `closed`) |
| `JOOBQUI_ACCOUNT_PASSWORD` | none | Password for `bin/joobqui accounts:create` (asked for when unset) |
| `JOOBQUI_CLIENT_IP_HEADER` | none | Header a trusted reverse proxy sets to the caller's address (`Fly-Client-IP` on Fly), used for the sign-up and sign-in limits. Without it every request behind a proxy counts as one client. Set it only if clients cannot forge the header |
| `JOOBQUI_UI_DIR` | public/ui | Where the built console is served from |
| `JOOBQUI_API_TOKENS` | none | Comma-separated SHA-256 hashes of bearer tokens (`echo -n "$TOKEN" \| shasum -a 256 \| cut -d" " -f1`) |
| `JOOBQUI_STREAM_PING_SECONDS` | 25 | How often the live stream re-checks a connection's session (1-3600) |
| `LOG_LEVEL` | INFO | Logging level, via `Log.setup_from_env` in JoobQ |
| `SMTP_HOST`, `SMTP_PORT`, `SMTP_USERNAME`, `SMTP_PASSWORD`, `SMTP_FROM`, `SMTP_FROM_NAME` | see `EmailService` | Mail sent by `EmailJob` |
| `JOOBQ_ENV` | | `test` lets the specs run (they flush Redis) |
| `CRYSTAL_WORKERS` | | Crystal runtime worker threads; CI runs the specs with 1 and 4 |
| `JOOBQ_PRO_LICENSE` | | Read by joobq-pro |

Nothing reads `STRIPE_*`, `BETA_*` or the pricing variables any more. If you set Stripe secrets on Fly, `fly secrets unset` removes them.

## Common Pitfalls

1. **Always use `struct` for CQL models**, not `class`
2. **Include full module path** when referencing other modules
3. **Request body keys must match what the console sends** (`req.string("email")` ...); check `frontend/services/api/liveDriver.ts` and `frontend/types/`
4. **Keep the contract in sync**: `frontend/docs/api-contract.md`, `contract.ts` and both drivers change together with the API
5. **Middleware order matters** in `src/handlers/stack.cr` - Rescuer first; the static console before the session handlers; the session loaded before `Authentication` looks at it
6. **Route params are already decoded** by `Api::Router`; do not decode them again
7. **Shared mutable state needs a lock**: use `Sync::Mutex` as `Api::LoginThrottle` does (CI runs the specs with `CRYSTAL_WORKERS` 1 and 4 to catch races)
8. **Generic `HTTP::Handler` subclasses must be wrapped in a concrete class** (see `src/handlers/session_handlers.cr`): the generic `Session::AuthenticationHandler(T)` in the chain crashes with SIGTRAP on the first request
9. **Do not name an exception property `status`**: Azu's error logger treats it as an HTTP error (`Api::Error` uses `http_status`)
10. **`crystal spec` flushes Redis**: run it only with `JOOBQ_ENV=test` against a throwaway Redis and database
11. **Sign-up is closed by default**: a new deployment has no way in until an account is made with `bin/joobqui accounts:create` or `JOOBQUI_SIGNUP` is opened
12. **Public paths** are in `SESSION_WHITELIST_REGEX` (`src/joobqui.cr`): `/`, `/accounts/new`, `/joobq/health/check*`, `/api/v1/*`, `/ui/*`. Anything else sends a signed-out visitor to `/ui/login`

## Middleware Stack

The application uses this middleware order (defined in `src/handlers/stack.cr`, started from `src/app.cr`):

1. `Handler::Rescuer` - Exception handling (first to catch all errors)
2. `Handler::Logger` - Request logging
3. `Handlers::SecurityHeaders` - Security headers (CSP, HSTS in production, ...)
4. `Api::StaticUi` - The built console under `/ui/`
5. `Handlers::SessionManager` - Loads the session and writes its cookies only when they change
6. `Handlers::Authentication` - Sends signed-out visitors of non-whitelisted paths to `/ui/login`
7. `Api::Handler` - The `/api/v1` API (JSON, WebSocket stream)
8. `JoobQ::APIHandler` - JoobQ's own REST endpoints under `/joobq/` (including the public `/joobq/health/check` that Fly checks)

Requests that none of these answer reach the Azu router, which has only the two redirects; an error there is rendered from `public/templates/error.html` for callers that accept HTML.

## Key Dependencies

| Shard | Purpose |
|-------|---------|
| azu | Web framework |
| cql | ORM/Database queries |
| session | Session management |
| joobq | Job queue library |
| joobq_pro | Workflows, metrics and Pro features |
| pg | PostgreSQL driver |

The Redis client, `crinja` and `cron_parser` are in `shard.lock` as dependencies of these. Azu loads Crinja for exactly one page: `public/templates/error.html`, which it renders for errors when the caller accepts HTML (`src/joobqui.cr` sets `c.templates.path = "public/templates"`, relative to the working directory). The app has no other templates.
