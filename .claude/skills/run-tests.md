# Run Tests Skill

Run the Crystal specs (and the console's tests) for JoobQUI.

## Read This First: the Specs Flush Redis

`ApiSpec.reset` (`spec/api/support.cr`) runs `FLUSHDB` on the Redis the specs use, and the specs under `spec/services/` write to the PostgreSQL database named by `DATABASE_URL`. The specs that touch Redis are marked pending unless `JOOBQ_ENV=test`. Only ever run them against a throwaway Redis and a throwaway database. Loading the app also needs `DATABASE_URL` and `SESSION_SECRET` to be set.

## Usage

```
/run-tests [options]
```

## Commands

### Run All Specs

```bash
JOOBQ_ENV=test REDIS_HOST=localhost REDIS_PORT=6391 \
  DATABASE_URL=postgres://postgres@localhost:5432/joobqui_test \
  SESSION_SECRET=spec-only-secret-0123456789abcdef0123456789abcdef \
  crystal spec
```

On macOS, four examples in `spec/api/static_ui_spec.cr` fail because the temp directory is a symlink; `TMPDIR=/private/tmp` makes them pass.

(`.github/workflows/ci.yml` runs the same thing with service containers, once with `CRYSTAL_WORKERS=1` and once with `4`, plus `crystal tool format --check src spec`.)

### Run a Specific File or Line

```bash
crystal spec spec/api/accounts_spec.cr        # with the environment above
crystal spec spec/api/accounts_spec.cr:12
```

### Verbose Output

```bash
crystal spec --verbose
```

## Test File Organization

```
spec/
├── spec_helper.cr
├── joobqui_spec.cr
├── cli_spec.cr                # the command-line tasks (accounts:create|role|erase|mfa:reset, invites:create)
├── config_spec.cr, lease_spec.cr, redis_config_spec.cr, redis_connection_spec.cr
├── api/                       # the /api/v1 server, one file per area
│   ├── support.cr             # ApiSpec: a server without a socket, helpers, reset
│   ├── access_support.cr      # AccessSpec: in-memory audit log, token store and directory, login as a role
│   ├── roles_spec.cr, access_*_spec.cr, alerts*_spec.cr, notification*_spec.cr, egress_spec.cr  # roles, audit, tokens, users, alerts, channels
│   ├── mfa_spec.cr, sso_spec.cr, recovery_spec.cr, accounts_spec.cr, signup_spec.cr, login_throttle*_spec.cr
│   ├── metrics_spec.cr, openapi_spec.cr, exports_spec.cr, jobs_spec.cr, schedules_spec.cr, retention_spec.cr, leader_spec.cr
│   ├── workflow_bulk_spec.cr, workflows_spec.cr, queues_spec.cr, dead_letters_spec.cr, telemetry_spec.cr
│   └── handler_spec.cr, stream_spec.cr, socket_spec.cr, static_ui_spec.cr
├── handlers/                  # the request pipeline and the session handlers
│   ├── stack_spec.cr, session_manager_spec.cr, session_revocation_spec.cr
├── schedules/timing_spec.cr   # cron and daylight-saving rules
├── crypto/fields_spec.cr      # sealed job fields
└── services/                  # the database-backed services and the migrations
    ├── account_service_spec.cr, account_governance_spec.cr, account_recovery_spec.cr, last_admin_spec.cr
    ├── access_db_spec.cr, channel_store_spec.cr, mfa_sso_db_spec.cr, migrations_spec.cr, smtp_client_spec.cr
```

## Writing a Spec

```crystal
require "./support"

describe JoobQUI::Api::Resources::Queues do
  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    ApiSpec.reset
  end

  it "lists the configured queues" do
    reply = ApiSpec.get("/api/v1/queues")

    reply.status.should eq(200)
  end
end
```

`ApiSpec.get` / `ApiSpec.post` run one request through the API handler with a bearer token (`ApiSpec::HEADER`); pass `headers: {} of String => String` to be anonymous and `csrf: false` to leave out `X-Requested-With`. Spec files that load the whole app start with `require "../../src/joobqui"` (see `spec/services/account_service_spec.cr`).

## Common Assertions

```crystal
result.should eq(expected)
result.should be_true
result.should be_nil
string.should contain("substring")
array.should be_empty
expect_raises(JoobQUI::Api::Invalid) { action.call(request) }
```

## Console Tests

In `frontend/`:

```bash
pnpm typecheck      # vue-tsc
pnpm test           # Vitest (utils, simulation, stores)
pnpm build          # the e2e tests start .output/server/index.mjs, which only a build creates
pnpm test:e2e       # Playwright against the built app in mock mode
```

`script/e2e` runs the whole stack (Redis, Postgres, joobqui, a workflow worker) under a real browser; see `frontend/docs/e2e.md`.

## Before a Commit

```bash
crystal tool format           # CI checks: crystal tool format --check src spec
```
