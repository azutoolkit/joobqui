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
    Auth --> Router["Azu::Router · /v1/console/*, /v1/organizations/*, /v1/environments/*, /oauth/*"]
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
| JoobQ Pro | 0.2.1 | Requires engine commit 2e5be17d145ead36d2d419c8ba4e4029837dd9c5 |
| JoobQ | pinned commit above | Required by Pro; newer engine tag 0.5.4 is not substituted |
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

## Phase 2 — tenant job API

Phase 2 adds organization-bound bearer tokens, PostgreSQL sessions, scoped Redis
leases, and `POST /v1/environments/{environment UUID}/jobs`. The existing legacy
`/api/v1` engine routes stay disabled in SaaS mode. Environment onboarding and
its persistence/durability report are the next gated phase; use pre-provisioned
environment records for this phase's API. Customer workers and queues remain on
customer infrastructure.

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

### Worker-published schemas

The customer worker publishes its own job types and queue associations:

```crystal
require "joobq"
require "./src/services/control_plane/job_registry"

JoobQUI::ControlPlane::JobRegistryPublisher.publish(
  JoobQ::RedisStore.instance.redis,
  MailJob,
  "mail",
  retries: 3,
  ttl: 24.hours,
)
```

This worker-side entrypoint does not boot the console. It derives the payload
schema from `MailJob.json_schema`, removes the engine envelope fields, and stores
a bounded version-1 entry at `joobqui:registry:v1:MailJob`. Namespaced job types use
their full Crystal name. The configured queue must match the customer's worker
queue. Publish after deploying schema changes. No customer class is loaded by
the console.

The supported schema subset includes objects/properties/required/additional
properties, arrays/items, enum, anyOf, nullable, primitive types, numeric bounds,
length/item bounds, and UUID/RFC3339 string formats. Integer token validation
matches Crystal's job wire format. Remote/local `$ref`, regex patterns, and other
unsupported validation keywords fail closed. Registry replies are at most 256 KiB,
pre-parsing depth is bounded, schemas allow at most 2,048 nodes and depth 24, and
validation has a 10,000-step budget. Payloads are objects and cannot override
`jid`, `queue`, `retries`, `max_retries`, `expires`, `status`, or `error`.

### Submit a job

Use HTTPS through the configured deployment proxy. Supply:

- `Authorization: Bearer <token>`.
- `Content-Type: application/json`.
- `Idempotency-Key`: 1–200 ASCII letters/digits or `_.:-`.

```json
{
  "job_type": "MailJob",
  "queue": "mail",
  "payload": {"message": "hello"}
}
```

A successful response is `202` with `{"job_id":"<UUID>"}`. Errors use
`{"error":{"code":"..."}}`. Authenticated clients can retrieve the OpenAPI 3.1
contract at `/v1/openapi.json`. Bodies are limited to 64 KiB and JSON depth 24.
Shared PostgreSQL limits are 60 submissions/minute per account/organization and
120/minute per environment. A `429` includes `Retry-After: 60`.

Object-key ordering is canonicalized for request fingerprints. Reusing a key for
a different body returns `409`. Completed responses, including schema/registry
validation failures, replay for 24 hours. An in-flight request returns `409`;
after the 30-second processing lease expires, the same identity can recover.
Redis atomically records admission and enqueues the job, retaining its receipt
for 48 hours. Recovery checks that receipt before rereading a possibly changed
registry. A cached PostgreSQL response needs no Redis commands.

An outcome-unknown Redis call is not automatically retried. Clients retry with the
same idempotency key. Deduplication depends on customer Redis persistence and
retention of the receipt; it is not an exactly-once execution guarantee. Audit
intent precedes enqueue and includes organization, environment, account and job
identity; success or recovery is recorded without payloads or credentials.

### Connection and resource policy

Every new customer connection requires `rediss://` with explicit ACL user/password,
system-trusted TLS certificates and hostname verification. DNS answers are checked
before connecting to a validated IP with the original hostname retained for SNI.
Mixed public/private answers, reserved/metadata addresses and IPv6 transition
bypasses are refused. There is no production private-address or TLS-verification
bypass. Allow outbound DNS and TCP to approved customer Redis endpoints in your
hosting network configuration.

Pools are keyed by organization, environment and credential revision. They allow
four connections per environment, 128 total per instance, up to eight waiters per
pool and a one-second checkout deadline. Up to 32 cached environment pools are
retained; idle pools are retired after five minutes on subsequent acquisition.
Rotation retires older pools, rejects stale revisions and closes borrowed sockets
when returned. DNS and TCP deadlines are two seconds; TLS/authentication and each
RESP command have five-second total deadlines. Protocol failures close the socket
and never silently replay writes. Redis outages do not affect process readiness.

Recommended console ACL commands are AUTH, SELECT, GET, SET, DEL, TYPE, RPUSH and
EVAL, restricted to published queue names and the registry/admission namespaces.
On Redis 7+, use read-only key permissions for `joobqui:registry:v1:*` and read/write
permissions for `joobqui:admission:v1:*` and the selected queues. Worker publishing
uses its own registry-write permission. This transport does not require CONFIG.
The next phase's optional durability probe will declare its additional commands.

### Repeatable real TLS checks

Install a TLS-enabled `redis-server`, OpenSSL, Python 3 and the locked Crystal
shards, then run:

```sh
CONTROL_TEST_DATABASE_URL=postgres://postgres:password@localhost/disposable_test \
  CRYSTAL_WORKERS=4 python3 scripts/test-control-plane-tls.py
```

The script creates a short-lived private CA, starts loopback-only Redis with a
restricted ACL user, runs the control-plane specs and removes the fixture. Its
private-address routing adapter exists only in test code. Tests exercise TLS trust
and hostname refusal, ACL failures, worker-compatible serialization, real Lua
admission, selected Redis databases, tenant isolation, cookie CSRF, simultaneous
requests, idempotency recovery, pool budgets, rotation and resource cleanup.

## Phase 2 acceptance record — 2026-10-31

- Final full Crystal regression suite: **980 examples, zero failures/errors/pending**
  against PostgreSQL, Redis and TLS/ACL fixtures.
- Focused control-plane suite: **29 examples, zero failures/errors/pending**,
  including the repeatable native TLS/ACL fixture with four Crystal workers.
- Official Azu CLI **0.1.62** built and reported its version successfully; Azu
  **1.0.5**, Crystal **1.22.2**, and the committed shard resolutions remain pinned.
- Release/static OCI build passed. Image `joobqui:phase2` is approximately 51 MiB,
  runs as the unprivileged `joobqui` user, and serves the generated SPA.
  Locally validated image ID:
  `sha256:259bab24ab31104e7a7c1baec650ad326ccfad177cb0c56754547969bce7a3a6`.
- Compose upgraded the existing Phase 1 database through both additive Phase 2
  migrations. Doctor reported valid configuration, reachable PostgreSQL and a
  current schema; repeated bootstrap preserved the existing membership.
- Container smoke checks passed liveness/readiness, restart, nested SPA navigation,
  token issuance, authenticated OpenAPI retrieval, token revocation and rejection
  of unknown environments. Legacy engine APIs remained unavailable in SaaS mode.
- Real TLS integration exercised the complete Azu → PostgreSQL → Redis path,
  worker-compatible job deserialization, admission deduplication and replay.
- OpenAPI 3.1 JSON and local references, source/spec formatting, and
  `git diff --check` passed.

Onboarding probes, durability classification and their additional Redis permissions
remain Phase 3. No customer endpoint or production credential was used for these
checks.

## Phase 3 — secure environment onboarding

The SaaS binary now exposes administrator-only onboarding operations:

| Operation | Route | Body |
| --- | --- | --- |
| Probe without saving | `POST /v1/environments/probe` | `redis_url` |
| Create after probing | `POST /v1/environments` | `slug`, `name`, `redis_url` |
| Rotate after probing | `POST /v1/environments/{UUID}/credentials` | `redis_url`, `expected_revision` |
| Refresh stored connection | `POST /v1/environments/{UUID}/probe` | `{}` |

Use an organization-bound administrator token. An environment-restricted token
cannot create another environment or probe arbitrary URLs. Membership and role
are read on every request. Cross-organization IDs return 404 before decryption or
network access. The shared PostgreSQL throttle permits ten administrator
operations per organization/account per minute; 429 responses include
`Retry-After: 60`. Browser session mutations also require the Phase 2 CSRF header.

All routes are described by the authenticated `/v1/openapi.json` document. A
successful probe returns 200; creation returns 201. Responses contain a report,
observation time, and, for saved environments, ID and credential revision. They
never contain Redis URLs, ACL credentials, sealed ciphertext, or raw Redis errors.
A successful authenticated connection may report Weak, None or Unverified; the
operator decides whether the observed persistence configuration is acceptable.

### Connect from a terminal

Use the Phase 2 token command to obtain an administrator token in a private file.
Create request/header files inside the ignored, private `secrets` directory, with
credentials entered through hidden prompts rather than command arguments:

```sh
umask 077
python3 - <<'PY'
import getpass, json
from pathlib import Path
root = Path('secrets')
root.mkdir(mode=0o700, exist_ok=True)
(root/'api_headers').write_text('Authorization: Bearer '+getpass.getpass('Administrator token: ')+'\nContent-Type: application/json\n')
(root/'environment.json').write_text(json.dumps({
    'slug': 'production', 'name': 'Production',
    'redis_url': getpass.getpass('Public Redis TLS URL: ')
}))
PY
curl --fail-with-body --header @secrets/api_headers \
  --data-binary @secrets/environment.json \
  https://console.example.com/v1/environments
rm secrets/environment.json secrets/api_headers
```

For a probe without saving, use the probe route and a body containing only
`redis_url`. For rotation, use the credentials route with the current
`expected_revision` and replacement `redis_url`. A stale revision returns 409.
A failed rotation preserves the old ciphertext, revision and pools; a successful
rotation increments the revision and drains old sockets as their borrowers
return. Other environments retain their own connections. A retry after an
ambiguous creation response may return a name conflict; use the environment list
in the subsequent console release to inspect the existing record.

### Destination and TLS policy

`require "joobqui/redis_endpoint"` provides the typed
`JoobQ::RedisStore::Endpoint.parse(url)` extension without booting JoobQ's default
configuration. Parsing and destination authorization remain separate operations.
The parser requires `rediss://user:password@hostname[:port][/database]`, validates
percent escapes and host labels, and rejects empty ACL credentials, fragments,
query options, ambiguous authorities, control characters and oversized URLs.
Percent-encode reserved characters in ACL credentials. Its inspection output is
redacted. Standalone Redis is the supported V1 topology; Cluster, Sentinel and
private networking are outside this release's support.

Before **every new socket**, all DNS answers must pass the public-address policy.
Private, reserved, metadata, IPv4-mapped and IPv6 transition destinations are
refused, including mixed public/private DNS responses. TCP connects to the
approved address; TLS uses the original hostname for SNI and certificate identity.
System CA verification is mandatory. No production configuration disables TLS
verification or enables private destinations. DNS and TCP each have a two-second
bound; TLS/authentication and commands each have a five-second total bound. Probe
work has a fifteen-second overall deadline that closes the active socket.

### Observed durability

The read-only probe runs `INFO persistence`, `INFO memory`,
`CONFIG GET appendfsync` and `CONFIG GET save`. It never changes customer Redis
settings, enumerates secrets through CONFIG, or loads customer worker code.

| Level | Required observations |
| --- | --- |
| Durable | `noeviction`, enabled AOF, healthy AOF write/rewrite status, verified `appendfsync always` |
| Weak | `noeviction` and healthy AOF with `everysec`/`no`, or healthy configured RDB snapshots |
| None | Eviction enabled, unhealthy persistence, or both AOF and snapshots disabled |
| Unverified | Missing or ACL-restricted evidence prevents a classification |

A report includes reason codes, `observed_at`, the observed policy, and available
memory byte counts. These are observations of Redis settings, not an execution or
data-loss guarantee. Missing evidence never becomes a Durable result. Narrow ACL
refusals produce Unverified rather than inventing persistence settings. Connection,
authentication, certificate and destination failures return sanitized 503 errors.

For probing, add `+info +config|get` to the environment's existing console ACL
permissions, retaining its selected key restrictions. No CONFIG write, ACL admin,
KEYS or FLUSH permission is required. Redis ACL subcommands cannot generally
restrict CONFIG GET to parameter names; the console itself requests only the two
settings above. Keep the customer-side publisher's registry-write permissions
separate. The test fixture's configuration-writing account is test-only and is
never used by the console.

### Resource and observation operations

Defaults are four connections/environment, 128 total connections/instance, eight
waiters/pool, a one-second checkout wait, 32 cached pools and five-minute idle
retirement. Probes share the same total connection budget as job admission, with
at most eight simultaneous probes per instance. Bounded maintenance sweeps idle
pools every minute, including periods without incoming requests. Rotation uses
organization/environment/revision pool keys and rejects stale revisions while the
new pool is resident. Old borrowed sockets close on return.

The following validated settings are available in `.env.example` and Compose:

| Setting | Default | Allowed range |
| --- | --- | --- |
| `JOOBQUI_REDIS_PER_ENVIRONMENT` | 4 | 1–32, at most total |
| `JOOBQUI_REDIS_TOTAL` | 128 | 4–2048 |
| `JOOBQUI_REDIS_CACHED_POOLS` | 32 | 1–512 |
| `JOOBQUI_REDIS_WAITERS` | 8 | 1–64 |
| `JOOBQUI_REDIS_CHECKOUT_MS` | 1000 | 100–1000 |
| `JOOBQUI_REDIS_IDLE_SECONDS` | 300 | 1–300 |
| `JOOBQUI_POLL_CONCURRENCY` | 8 | 1–8 |

Reserve budget for probes when choosing environment and pool limits. An exhausted
budget returns 503 without creating another connection. Fleet polling in the
next phase must use the same concurrency ceiling. Protected `/metrics` now exposes
connection count, pool pressure, probe attempts/failures, durability observation
counters and aggregate environment status. No credential or tenant-identifying
labels are emitted. Process counters reset on restart; environment status is the
last recorded observation in PostgreSQL, not a continuous availability claim.

A refresh failure marks only the requested revision disconnected and records a
safe reason and timestamp. Revision checks prevent a late probe from overwriting
new credentials' observations. Customer Redis outages never change application
readiness. Phase 4 will display these stored observations and their age.

Phase 3 adds no database schema migration: it uses the existing versioned
credentials and JSONB observation columns. Upgrade with the normal one-shot
migration command and image replacement from the deployment section. PostgreSQL
backups plus the encryption key ring remain required for recovery; credential
rotation does not replace the encryption-key rotation runbook.

### Phase 3 acceptance record — 2026-10-31

- Full Crystal regression suite: **990 examples, zero failures/errors/pending**.
- Real TLS/ACL control-plane suite: **39 examples, zero failures/errors/pending**,
  with both one and four Crystal workers. Tests include actual AOF/RDB/eviction
  changes, ACL-restricted evidence, Azu onboarding and rotation, wrong credentials,
  revision races, cross-organization refusal, deadlines, pool pressure and drain.
- Release/static production image passed; validated image ID:
  `sha256:3b1577653edad76598acd4b1a8c0f343f77e81882f5b5843d16e3f881c8856e3`.
- Existing Compose installation upgraded, repeated migrations/bootstrap succeeded,
  and doctor reported the current schema. Liveness/readiness and nested UI routes
  returned 200. Legacy engine routes remained unavailable.
- Actual production-image onboarding refused loopback Redis destinations and
  plaintext URLs, saved no failed credentials, and retained application readiness.
  Protected metrics, secret-free logs/responses and absence of default JoobQ store
  initialization were verified. Positive network tests used isolated TLS fixtures.
- The standalone `JoobQ::RedisStore::Endpoint.parse` import compiled and printed
  only redacted inspection output, without configuring the engine.
- OpenAPI JSON/local references and JSON Schema 2020-12 structural checks passed,
  along with Crystal formatting, Compose configuration and `git diff --check`.

The new DaisyUI console and fleet UI integration remain the Phase 4 confirmation
gate. The existing UI is available separately as an explicitly marked synthetic
preview; see [preview screenshots](previews/README.md).

## Phase 4 — tenant console and release operations

The default image now serves the new **Nuxt 4 / Vue 3 / Tailwind 4 / DaisyUI 5**
SPA at `/ui/`. It contains an original AI-Ops-style layout, organization and
environment selectors, paginated fleet telemetry, a connection wizard, light/dark
themes, and a read-only Vue Flow explorer. The self-hosted frontend remains the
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

### Live data and explicit demo mode

Authorized endpoints now include `GET /v1/organizations`, `GET /v1/environments`
and `GET /v1/fleet`. Environment pages contain at most eight records and a
`next_offset`; membership discovery is bounded to 100 organizations. Fleet reads
have an instance-wide concurrency ceiling of eight, a twelve-second engine-read
deadline, a ten-second organization/environment/revision cache and a shared
PostgreSQL limit of 30 requests/minute per organization.

The fleet reader uses fixed JoobQ SDK keys: HGET on global processed/completed/
retry counters and ZCARD on the delayed/dead-letter sorted sets. Grant console
ACL users **HGET and ZCARD** for these specific `joobq:stats:*`,
`joobq:delayed_jobs` and `joobq:dead_letter` keys in addition to earlier permissions.
It never scans customer keys or loads customer classes. Totals exclude failed
reads. Each row includes an observation timestamp and explicit failure; the UI
retains timestamps, marks stale samples, and clears old scope state immediately
when the organization or environment changes. Late responses are discarded even
if an abort races with parsing. The live chart shows only successful samples
collected while this page is open. Redis counter resets restart that series.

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
- **Redis unavailable:** check public DNS answers, certificate chain/hostname,
  ACL username/password, selected database and outbound DNS/TCP access. Mixed
  private/public answers are rejected. Raw URLs and driver errors are not logged.
- **Unverified durability:** grant INFO and CONFIG GET if appropriate; missing
  evidence is not replaced with guessed settings. Check observation age before
  relying on a saved assessment.
- **Fleet partial failures:** check HGET/ZCARD ACL permissions, pool-pressure and
  probe-failure metrics. More replicas multiply the per-instance connection budget.
- **429:** fleet limits are shared by organization, so multiple browser tabs share
  the budget. Respect Retry-After and avoid tight refresh loops.
- **PostgreSQL unavailable:** run doctor, check the current migration and the
  connection budget across all replicas; customer Redis is not part of readiness.
- **Credential rotation/recovery:** use expected revisions; retain PostgreSQL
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
