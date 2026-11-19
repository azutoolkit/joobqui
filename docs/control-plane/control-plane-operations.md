---
description: >-
  Creator architecture and production runbook for the JoobQUI SaaS Control Plane
  (src/control.cr) — Authly OAuth 2.0/PKCE identity, multi-tenant organizations,
  CQL migrations, key rotation, and CLI operations.
icon: tower-observation
---

# 🗼 SaaS Control-Plane Architecture & Operations

The SaaS binary (`bin/joobqui`, built from `src/control.cr`) serves the static multi-tenant console (`/ui/`), health & Prometheus metrics (`/health/live`, `/health/ready`, `/metrics`), first-party Authly OAuth 2.0 / OIDC / PKCE endpoints (`/oauth/*`, `/auth/*`), and the multi-tenant `/v1/*` control-plane and operations gateway API.

```mermaid
flowchart TB
    Req["Incoming HTTP Request"] --> ReqId["Azu::Handler::RequestId & RequestLog"]
    ReqId --> Ops["ControlPlane::OperationsHandler · /health/*, /metrics, /, /documentation"]
    Ops --> Static["Api::StaticUi · Serves /ui/* Nuxt Console"]
    Static --> Boundary["ControlPlane::ApiBoundary & RequestBodyLimiter"]
    Boundary --> Auth["ControlPlane::AuthenticationHandler · Session, Bearer & CSRF"]
    Auth --> Router["Azu::Router · /v1/console/*, /v1/organizations/*, /oauth/*"]
```

## Verified toolchain

Selected upstream stable Git tags, including the verified releases on 2026-10-30:

| Component | Selected release | Notes |
| --- | --- | --- |
| Azu | 1.0.5 | Latest stable tag, application-scoped API and Azu::Testing |
| Azu CLI | 0.1.62 | Verified matching tag and manifest; native MCP tooling |
| CQL | 1.0.2 | Latest stable tag; existing self-hosted account models |
| Crystal | 1.22.2 | Latest stable tag; build image and local tool version |
| Session | 1.0.32 | Stable tag has an upstream manifest reporting 1.0.31 |
| JoobQ Pro | ~> 0.5.0 | First release on JoobQ 0.7.1 |
| JoobQ | 0.7.1 | Required by Pro; Redis 6.2 or newer |
| PostgreSQL driver | 0.31.0 | Locked with crystal-db 0.15.0 |

Version discovery used `git ls-remote --tags` against the official repositories,
selecting semantic versions without prerelease suffixes. Runtime and tooling
lockfiles are committed independently. Their transitive Git revisions are locked,
even where upstream manifests use branches. No build ignores compiler constraints.

The control-plane domain uses immutable typed records and explicit PostgreSQL row
mappings. CQL remains the supported persistence integration for the existing
account application. There is no invented `Azu::Model` API or driver in domain
contracts. Portable `JoobQPro::Tenancy` contracts live in
`src/services/control_plane/tenancy.cr` until they are published in a subsequent Pro release;
the released Pro dependency is not modified or monkey-patched.

For official tooling, install Crystal 1.22.2, git, and readline development headers,
then run `scripts/azu version`. This installs and builds the locked official CLI
from `tools/`. Run the resulting CLI from the application root when generating
application code. The application's migration runner retains its existing shared
advisory-lock protocol to interoperate safely with self-hosted migrations.

## First deployment

Requirements: Docker Engine with Compose v2 and Python 3 for generating secrets.
All commands below run in the repository root. Do not run this against an existing
production database until its backup has been verified.

```sh
cp .env.example .env
python3 scripts/init-secrets.py
docker compose build
docker compose up -d
docker compose exec app joobqui doctor
curl --fail http://127.0.0.1:4000/health/ready
```

Private shard source builds need `JOOBQUI_BUILD_TOKEN_FILE` pointing at a file
containing a GitHub token with read access to joobq-pro. In managed networks,
`JOOBQUI_BUILD_CA_FILE` may point at the provided CA bundle. These enter the build
as secrets, never build arguments or image layers. Published release images do
not need either build secret: set `JOOBQUI_IMAGE` and use `up --no-build`.
Release-image publication is configured in CI; this change does not publish one.

Compose starts PostgreSQL, runs a one-shot migration, then starts the app. There
is no customer Redis, worker process or additional control-plane Redis. The
optional `dev` profile adds an unpublished throwaway Redis fixture.

Create the first organization and administrator explicitly. Read the initial
password from a temporary secret file, then remove that file after bootstrap:

```sh
# Create secrets/bootstrap_password with your password (12–72 bytes).
# chmod 0444 secrets/bootstrap_password (the secrets directory stays 0700).
docker compose run --rm --no-deps \
  -e JOOBQUI_BOOTSTRAP_PASSWORD_FILE=/run/bootstrap_password \
  -v "$PWD/secrets/bootstrap_password:/run/bootstrap_password:ro" \
  app bootstrap acme 'Acme' admin@example.com admin
```

Bootstrap reuses an existing active account with the exact email. Repeating the
same organization/admin mapping is safe. It refuses to grant another account
admin access to an existing organization. It never infers memberships by domain.

For HTTPS, set `JOOBQUI_DOMAIN` to a public DNS name pointing to this host and run:

```sh
docker compose --profile https up -d
```

Only Caddy publishes public ports; the app binds to host loopback by default.
Persist the Caddy volumes and allow ports 80/443 for certificate issuance.

## Configuration and health

Required values accept either a direct environment variable or a corresponding
`_FILE` path, but never both:

- `DATABASE_URL`: PostgreSQL connection string.
- `JOOBQUI_ENCRYPTION_KEYS`: ordered `id:base64` keys, each decoding to 32 bytes.
- `JOOBQUI_METRICS_TOKEN`: at least 32 characters.

`JOOBQUI_DB_POOL_SIZE` defaults to 20 and allows 2–100. Each replica consumes up to
that budget; reserve capacity for migrations and administrative commands. Pool
query parameters in the URL cannot override these bounds. Checkout and connection
timeouts are five seconds. `PORT` defaults to 4000. Secret files are read at start. The generator uses a private 0700 directory
and 0444 files so Compose bind mounts are readable by the non-root container.
Preserve the directory permissions; use your deployment secret manager in production.

- `/health/live`: process HTTP responsiveness; no database or customer checks.
- `/health/ready`: required control-plane migration is present and PostgreSQL answers.
- `/metrics`: requires `Authorization: Bearer <metrics token>`.
- `joobqui doctor`: configuration, PostgreSQL and migration status, without secrets.
- `joobqui version`: application/framework/compiler versions, without configuration.

On SIGTERM, Azu stops accepting requests and drains existing requests, then the
application stops its bounded retention task and closes PostgreSQL. Compose
allows 60 seconds for the default 30-second request drain and maintenance cleanup.
Application request logs are JSON and omit URL
paths, queries and bodies. Never enable driver-level credential logging.

## Upgrade and rollback

```sh
# Back up first, then select an immutable release tag or digest in .env.
docker compose pull app migrate
docker compose run --rm --no-deps migrate
docker compose up -d --no-build app
docker compose exec app joobqui doctor
```

For source builds, replace pull with `docker compose build`. Migrations are
transactional and serialized by CQL's PostgreSQL advisory lock. A migration
failure exits nonzero. The server refuses an unmigrated database. New deployments
must preserve expand/contract compatibility with the previous release; rollback
by selecting its image, without running destructive down-migrations.

## Back up and restore

```sh
umask 077
docker compose exec -T postgres pg_dump -U joobqui -d joobqui -Fc > control-plane.dump
# On an isolated replacement database, with application replicas stopped:
docker compose exec -T postgres pg_restore -U joobqui -d joobqui \
  --clean --if-exists --no-owner < control-plane.dump
docker compose run --rm migrate
docker compose up -d app
```

Back up `secrets/encryption_keys` separately using your secret manager. A database
backup without those keys cannot decrypt customer connection configuration. Keep
session/token revocation implications in mind when restoring an older snapshot.
Verify restore and decryption in an isolated environment before retiring backups.

## Key rotation

Generate a new random 32-byte key with a new identifier. Prepend it to the ring
while retaining old keys; deploy the ring to every replica. New environment writes
use the first key. Re-seal each environment with the new key through the authorized
credential-update flow once Phase 3 is available. Keep old keys until no live
ciphertext or retained backup requires them. Never rotate by overwriting a key
under the same identifier. Ciphertexts authenticate their organization/environment
binding; copying one to another tenant does not make it readable.

## Verification and dependency updates

```sh
shards install --frozen
CONTROL_TEST_DATABASE_URL=postgres://postgres:password@localhost/isolated_test \
  crystal spec spec/control_plane
crystal build src/control.cr
```

Integration specs add records to the named database; use a disposable database.
They cover concurrent migrations, isolation, ciphertext tampering, rotation,
idempotency contention/recovery, ownership constraints, shared session revocation,
shared throttling, advisory locks, health and protected metrics.

To update dependencies, verify official stable tags, edit exact direct pins,
resolve both lockfiles in a review branch, then run control-plane integration,
legacy specs, CLI build, static console generation and container smoke checks.
Update this compatibility table and image tags together. Never edit a lockfile
by hand or let production resolve moving dependencies.

Self-hosted operators should use `Dockerfile.selfhosted`, the original deployment
configuration, and `deploy/selfhosted.env.example`. Its legacy Redis dependency
is intentionally separate from the SaaS entrypoint.

## Phase 1 acceptance record — 2026-10-30

- Full Crystal suite: **964 examples, zero failures/errors/pending** against
  PostgreSQL and Redis fixtures, using Crystal 1.22.2 and the resolved lockfile.
- Isolated control-plane suite with `CRYSTAL_WORKERS=4`: **13 examples, zero
  failures/errors/pending**, including concurrent claims and migrations.
- Official Azu CLI release tag 0.1.59 installed, built and executed successfully.
- Production static console generation and release/static OCI build passed. The
  final image is approximately 49 MiB and runs as the unprivileged `joobqui` user.
- Compose fresh installation, one-shot migrations, doctor, bootstrap and repeated
  bootstrap passed. Liveness/readiness and nested SPA routes returned 200;
  unauthenticated metrics returned 401 and legacy job APIs returned 404.
- Upgrade from an existing account schema preserved the existing password hash
  and established the explicit administrator membership.
- PostgreSQL custom-format dump/restore passed, including authenticated decryption
  of restored environment credentials with the retained key ring.
- Source/spec formatting and `git diff --check` passed.

The HTTPS profile's Compose configuration was validated; live certificate
issuance requires the operator's public DNS name. Tenant HTTP APIs and the new
DaisyUI dashboard remain the subsequent gated phases.

## Azu Toolkit MCP for implementation work

The development workspace now includes the native [Azu Toolkit MCP
server](https://github.com/azutoolkit/mcp), checked out at
`7f227b3bef91e8cb5c615d8d445a0b7c060208e4` (server version 0.1.0).
It was built with Crystal 1.22.2 in the `joobqui-build` development container.

Local setup, kept outside the application repository:

- Checkout: `/workspace/azu-mcp`.
- Configuration: `/workspace/azu-mcp-runtime/config.yml`.
- Stdio bridge: `/workspace/azu-mcp-runtime/azu-mcp`.
- Private index and evidence: `/workspace/azu-mcp-runtime/`.

The configured `joobqui` workspace allows source inspection and indexing, with
application execution disabled. JoobQ Pro source access is explicitly configured.
The independent MCP protocol test passed discovery, prompts/resources, indexing,
source citations, repository exclusions, and argument-boundary checks. Actual MCP
tool calls inspected the workspace and capabilities and searched/read installed
Azu endpoint/request-context code, CQL transactions, and JoobQ job serialization.
Refresh the index after dependency changes and retain source digests with findings.

For native client integration, follow the upstream [client
instructions](https://github.com/azutoolkit/mcp/blob/main/docs/clients.md).
The current stdio bridge requires the development container to remain available;
client registration and tool discovery in a new Codex session are separate steps.

MCP's production operation adapters are preview functionality requiring coordinated
CLI/core changes. Use available source evidence with the pinned stable application
stack; verify adapter capabilities before selecting a generator or reviewed
operation. The MCP server runs in the development environment and adds no service
to the production Compose deployment. Subsequent implementation phases retain their confirmation
gates.

## Phase 2 — organization-bound tokens and sessions

Phase 2 adds organization-bound bearer tokens and PostgreSQL sessions. The existing
legacy `/api/v1` engine routes stay disabled in SaaS mode. The control plane does not
connect to a customer's Redis or PostgreSQL, accepts no job, and stores no connection
details for them: customer workers, queues and data stay on customer infrastructure.
(An earlier design for a tenant job API and for onboarding customer Redis connections
was removed before launch; its code and its documentation are gone.)

### Upgrade and credentials

Run the migration container before replacing application replicas. The additive
Phase 2 migrations create `control_tokens` and add environment/job audit context.
The server refuses to start until these migrations exist. Bootstrap now prints
non-secret organization/account IDs, including on an idempotent repeat.

```sh
docker compose run --rm migrate
# Bootstrap's JSON output supplies ORGANIZATION_UUID and ACCOUNT_ID.
# Optional ENVIRONMENT_UUID restricts a token to one environment.
umask 077
docker compose run --rm --no-deps app token ORGANIZATION_UUID ACCOUNT_ID ENVIRONMENT_UUID > token.txt
```

Tokens are shown only when issued, stored as SHA-256 digests, and expire after
30 days. Each request rechecks the account's activation and current organization
membership/role. An organization-bound token cannot select a different organization.
An environment-restricted token cannot select another environment, even within
its own organization. Keep the token file private. To revoke it:

```sh
install -m 0444 token.txt secrets/revoke_token
docker compose run --rm --no-deps \
  -e JOOBQUI_REVOKE_TOKEN_FILE=/run/revoke_token \
  -v "$PWD/secrets/revoke_token:/run/revoke_token:ro" app token-revoke
rm secrets/revoke_token
```

File-backed secrets must be readable by container UID 10001. Put a read-only
copy under the private `secrets/` directory when the host token file is 0600;
use 0444 on that copy and preserve the directory's 0700 permissions.

PostgreSQL-backed session credentials can be supplied as a bearer token with
`X-Organization-ID`, or as `joobqui.control_session` with that header. Cookie
mutations also require `X-Requested-With: joobqui`. Cookie issuance belongs to the
sign-in flow; this phase does not expose legacy sign-in routes to SaaS tenants.

## Phase 4 — tenant console and release operations

The default image now serves the new **Nuxt 4 / Vue 3 / Tailwind 4 / DaisyUI 5**
SPA at `/ui/`. It contains an original AI-Ops-style layout, an organization
selector, light/dark themes, and a read-only Vue Flow explorer. The self-hosted frontend remains the
default for `Dockerfile.selfhosted`; its source directory and legacy API stay
separate from the SaaS entrypoint. The SaaS build selects `frontend/console` with
`NUXT_CONTROL_PLANE=true`; production still runs one non-root Crystal process.

### Sign in and choose an organization

An administrator can issue an organization/environment-bound credential with the
existing `joobqui token` command. For an account that must switch organizations,
issue a one-hour account credential instead:

```sh
docker compose run --rm --no-deps app session ACCOUNT_ID
```

Paste the credential into the console. An account credential also requires an
initial organization UUID from bootstrap. The selector then lists that account's
memberships and enforces the current role in each organization. Organization-bound
credentials expose only their own organization; environment-restricted
credentials expose only their environment. Neither an email domain nor a browser
selector grants membership.

`POST /v1/console/session` exchanges a validated bearer credential for a separate
opaque browser session. The cookie is Secure, HttpOnly and SameSite=Strict, with a
maximum one-hour lifetime bounded by the source credential. PostgreSQL stores
only its hash and source hash. Every authenticated request checks source expiry,
source revocation, account activity and current membership. Sign-out revokes the
browser session transactionally with its audit entry, retaining the source
credential for automation. `token-revoke` also supports account and browser
credentials; revoking a source invalidates dependent browser sessions across
replicas. No credential enters localStorage, sessionStorage, URL parameters or
frontend runtime configuration. The selected organization ID, theme preference and sidebar preference
are the persisted browser settings.

Production browser access requires HTTPS; use the Caddy profile from the install
section. Browser-session creation and expiry add migration **20261031000003**,
which expands the schema without changing earlier migration ledger entries.
Run the one-shot migration before starting the new image. The previous image can
still use its earlier schema and health check during rollback.

### Explicit demo mode

`/ui/?demo=1` explicitly enables deterministic fixtures with a persistent banner.
Demo mode never opens customer connections, submits jobs, or saves credentials.
Live errors never switch into it. The Vue Flow example includes zoom, fit,
minimap, node inspection and keyboard-accessible step details. Live workflow
history shows an unavailable state: optional durable customer PostgreSQL history
and its integration remain outside V1.

### Frontend compatibility and validation

- Nuxt **4.6.2**, Vue **3.5** (resolved version in pnpm lock), Tailwind **4.3.3**.
- DaisyUI **5.7.50**, verified stable from npm on 2026-10-31 and pinned exactly.
- Vue Router **5.4.0**, matching Nuxt 4.6.2's declared `^5.4.0` requirement; the
  prior root Router 4 dependency did not provide Nuxt's type-checking plugin.
- Chart strokes bind to native `var(--color-primary)`; themes define native
  DaisyUI variables. No commercial Nexus assets are included.

Use the locked toolchain and review builds/tests before updating these versions:

```sh
cd frontend
pnpm install --frozen-lockfile
NUXT_CONTROL_PLANE=true pnpm typecheck
pnpm test
NUXT_CONTROL_PLANE=true NUXT_APP_BASE_URL=/ui/ pnpm generate
pnpm exec playwright install chromium
pnpm exec playwright test -c playwright.console.config.ts
```

The existing frontend's default type check/build and unit tests remain applicable
to self-hosted deployments. OpenAPI validation uses the fully pinned Python tool
requirements in `tools/openapi-requirements.txt`:

```sh
python3 -m venv /tmp/joobqui-openapi
/tmp/joobqui-openapi/bin/pip install -r tools/openapi-requirements.txt
/tmp/joobqui-openapi/bin/python scripts/validate-openapi.py
```

### Automated Compose smoke checks

CI builds the locked application, validates all eleven OpenAPI operations, runs
frontend/type/browser/accessibility checks, and publishes tagged images only
after validation. Production images are published to `ghcr.io/<owner>/joobqui:<tag>`
from `v*` tags. Keep the prior image tag/digest for rollback. Operators pulling a
published image need neither Crystal/Node nor private shard credentials; registry
access is required if the GHCR package is private.

The separate `integration` Docker target contains a compiled test runner and is
never published as the application. The CI-only `deploy/compose.smoke.yml`
overlay provisions an isolated TLS Redis fixture. Its test adapter authorizes
only fixture destinations; the production binary has no private-destination or
certificate-verification bypass. The suite exercises real PostgreSQL/TLS Redis
onboarding, enqueue, replay, rotation, resource bounds and advisory-lock
contention. Two production HTTP replicas exercise shared rate limits and
revocation, followed by application restart and readiness checks.

Run this only in a disposable Compose project, with OpenSSL and Python installed:

```sh
docker build -t joobqui:ci .
docker build --target integration -t joobqui:integration .
JOOBQUI_IMAGE=joobqui:ci JOOBQUI_INTEGRATION_IMAGE=joobqui:integration \
  python3 scripts/compose-smoke.py
```

Private shard credentials are needed only at image build time, as described in
the earlier BuildKit secret instructions. The script reuses existing secrets and
creates a separate `release-smoke` organization, so it is a test command rather
than an operator installation command. Cleanup uses:

```sh
docker compose -f compose.yml -f deploy/compose.smoke.yml down
```

### Focused troubleshooting

- **Sign-in rejected:** use an active, unrevoked credential and its organization
  UUID for account sessions. Confirm membership and current role. Cookies require
  HTTPS. Reload after another tab changes the browser credential.
- **PostgreSQL unavailable:** run doctor, check the current migration and the
  connection budget across all replicas.
- **Credential rotation/recovery:** retain PostgreSQL
  backups and the full encryption key ring. Follow the earlier backup, restore,
  key-rotation and application-rollback procedures rather than down-migrating.

### Phase 4 acceptance record — 2026-10-31

The [release validation record](release-readiness.md) contains the final image ID,
994-test Crystal result, 298-test frontend result, browser/accessibility checks,
two-replica Compose exercise, backup/key recovery and rollback evidence. Screenshots
were captured from the production Azu-hosted SPA, with demo data clearly marked.
The test-only integration artifact uses its own PostgreSQL database and never
changes the application's encryption key ring.

For development-only recovery exercises, `scripts/check-recovery.cr` can seed a
known sealed fixture in a disposable source database and verify it after restore,
including retained-key recovery and missing-key refusal. It requires the locked
Crystal development toolchain and explicit `RECOVERY_MODE`, `RESTORE_DATABASE`,
`RECOVERY_ORGANIZATION` and `RECOVERY_ENVIRONMENT` settings; it is not an operator
installation command or part of the production image. Standard operator backup/
restore commands remain in the earlier recovery section.

### CQL persistence models

The control-plane and licensing tables are mapped in `src/models/control_plane/`
under `JoobQUI::ControlPlane::Records`. The models use `CQL::Model` with the
existing PostgreSQL key types: UUIDs, text keys, and `Int64` audit IDs. Memberships
retain their `(organization_id, account_id)` composite key. The table named
`control_rate_limits` maps to `Records::ControlRateLimit`.

Models borrow the database or transaction connection supplied by their caller:

```crystal
Records::Environment.on(db)
  .where { organization_id == tenant_id }
  .order(:slug).all

Records::OrganizationMembership.update(tx.connection)
  .set(role: "operator")
  .where(organization_id: tenant_id.to_s, account_id: account_id).commit
```

Use `Record.on(db)` for queries and `Record.insert(db)`, `Record.update(db)`, or
`Record.delete(db)` for writes. Within a transaction, pass `tx.connection` to
keep every operation on that transaction. These entrypoints reuse the existing
pool; the schema metadata does not connect to a database. Unbound Active Record
operations such as `Record.create!` or instance `save!` are not the persistence
interface for these records. Explicit inserts preserve supplied token hashes,
billing event IDs, and UUIDs instead of generating replacement keys.

Always include both membership key columns when updating or deleting a single
membership. For control tokens, `id!` is the token hash primary key;
`management_id` is the separate public UUID stored in the `id` column. Other
natural keys are exposed by their column names as well as the CQL `id!` alias.

SQL migrations remain authoritative for defaults, checks, indexes, and foreign
keys. The CQL schema is mapping metadata and must not be used to rebuild tables.
PostgreSQL-specific locking, fenced updates, and atomic rate-limit expressions
remain SQL. Database-clock expiration and verification timestamps continue to
use PostgreSQL time. Model integration coverage lives in
`spec/control_plane/models_spec.cr` and runs with `CONTROL_TEST_DATABASE_URL`.
