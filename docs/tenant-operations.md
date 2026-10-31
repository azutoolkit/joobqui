# Hosted tenant operations

The hosted console is the customer's UI. Customers do not deploy the self-hosted
console to use the SaaS offering. A separate SaaS-owner administration interface
has not been built: operators provision organizations and initial administrators
using `joobqui bootstrap` as described in `control-plane-operations.md`.

The self-hosted application remains a separate deployment with its original UI
and `/api/v1` routes. Hosted pages use only authorized `/v1/environments/{env}`
APIs. A tenant never selects an arbitrary Redis URL in a data request.

| Page | Viewer | Operator / admin |
| --- | --- | --- |
| Jobs | Waiting, processing, delayed jobs; redacted JSON inspection | Enqueue a published job type with schema validation and idempotency |
| Queues | Waiting, processing and processed counts; paused state | Pause / resume new worker claims |
| Dead letter queue | Inspect failed jobs and payloads | Redrive one observed member to its original queue |
| Workers | Registered worker metadata | Read-only; no process management |
| Workflows | Execution metadata and first 25 Redis history events for a selected run | Read-only; no signal, cancel or termination |
| Schedules | Published definitions, pause state and last-run metadata | Pause / resume when the publisher explicitly advertises worker support |
| Connect environment | Unavailable | Admin only: existing probe/create/rotate flow |

Pages select the first accessible environment when opened from the fleet view.
All-environments mode belongs to Fleet; operational pages always address one
selected environment. Organization/environment changes abort requests, clear
expanded payloads and discard late results. Live failures never substitute demo
fixtures. `?demo=1` is visibly marked and disables mutation controls.

## Publish worker metadata

The SaaS process never loads customer job classes, local scheduler configuration
or workflow implementations. Publish job schemas from inside the worker as
before; publication also indexes that schema's queue for discovery:

```crystal
require "joobqui/registry_publisher"
JoobQUI::ControlPlane::JobRegistryPublisher.publish(redis, MailJob, "mailers")
```

`redis` is the worker's existing Redis connection or pooled client, exposing
`command(Array(String))`. The schema publisher needs SET and ZADD permissions.
The console also discovers queues from up to 50 live worker registrations; queues
without workers or a publication cannot reliably be discovered without a
keyspace scan. Publish configured empty queues explicitly:

```crystal
require "joobqui/operations_publisher"

schedules = JSON.parse(%([
  {"id":"billing-daily-42","name":"Daily billing",
   "expression":"0 2 * * *","timezone":"UTC",
   "queue":"critical","job_type":"BillingJob"}
]))
JoobQUI::OperationsPublisher.publish(redis, ["critical", "mailers"], schedules,
  schedule_controls: true)
```

Call after registering worker configuration and again when it changes. Supply the
actual stable schedule IDs used by `JoobQUI::Schedules::State`. Set
`schedule_controls: true` **only** if the worker scheduler honors that shared
pause state. Otherwise leave it false: definitions are still readable but pause
controls stay disabled. This is an explicit compatibility assertion, not an
automatic patch to arbitrary customer scheduler code. The catalog is versioned,
limited to 100 queues / 100 schedules and 64 KiB, and contains metadata only.
The last publisher replaces the catalog; use one authoritative publisher with the
full configuration. Metadata remains until replaced and is not proof that a
worker is alive.

## Bounds and Redis permissions

Reads use fixed SDK keys, bounded Lua scripts and 25-record pages (except the
bounded native build-set cursor described below);
queue discovery examines at most 100 queue-index entries and 50 worker records.
No KEYS or unbounded keyspace scan is used. Records over 16 KiB, malformed rows,
expired workers and response-size overflows are counted as skipped. A response
holds at most 180 KiB of row data plus bounded metadata. Redaction matches secret,
password, token, credential, authorization and API-key field names recursively.
It is a convenience, not a guarantee that arbitrary customer payload text is
free of secrets. Authorized viewers can inspect other payload fields.

The per-account/environment shared PostgreSQL limit is 120 operations/minute;
429 includes Retry-After. Existing enqueue and fleet limits remain separate.
Offsets are bounded to 100000; concurrent workers may shift positional pages.
Totals describe the Redis collection and may include malformed or expired entries.
Queue discovery is bounded, not an exhaustive fleet-wide catalog.

In addition to the established TLS/ACL requirements, operational reads require
EVAL with GET, HGET, ZRANGE, ZREVRANGE, ZCARD, LLEN, LRANGE, EXISTS and HEXISTS on
the relevant engine/catalog keys. Controls additionally need SET, DEL, ZSCORE,
HSETNX, HDEL, RPUSH, ZREM and HINCRBY. Grant only needed commands/key patterns;
a metadata-only ACL user will receive an explicit dependency failure for actions
it cannot perform. Redis ACLs do not replace the console's organization, token
restriction and membership checks.

## Redrive semantics

Redrive requires an Idempotency-Key plus the observed position and SHA1 member
revision. The revision is a compare-and-set hint, not an authorization token.
The server uses a fixed DLQ key and the member's own queue and payload; callers
cannot choose the destination or supply replacement worker code. A changed
member returns 409 and must be refreshed. The job keeps its original ID, resets
its stored max_retries, clears the error and receives a 24-hour expiry.

PostgreSQL claims/replays last 24 hours. The atomic Redis operation reserves a
48-hour recovery marker before queue insertion; an admission failure removes the
marker, retaining the DLQ member. A retry after a lost response or PostgreSQL
completion failure recovers from the marker. Deduplication depends on customer
Redis retaining those markers and its configured durability. This does not
promise exactly-once execution. Pause/resume are idempotent desired-state writes;
concurrent operators use last-writer-wins. Every control records audit intent
before accessing the mutation adapter, then records success.

## Preview and deployment

The source preview is port 3100. Use `/?demo=1` for explicit fixtures and navigate
the operational sidebar. Production uses the same single non-root application
image and `/ui/` SPA hosting; PostgreSQL is still the only mandatory control-plane
service. No new migration or background worker is required for these pages.

```sh
JOOBQUI_IMAGE=joobqui:tenant-operations docker compose run --rm migrate
JOOBQUI_IMAGE=joobqui:tenant-operations docker compose up -d app
```

The image above is a **local build tag**, not a published registry release.
Keep the previous image for rollback. Read the backup/key-ring runbook before
upgrading an actual deployment.

Screenshots `previews/tenant-operations-*.png` use real PostgreSQL authentication
and TLS Redis with isolated fixture records. They are not customer production
data. `previews/overview-dark.png` shows the separate self-hosted UI in visibly
marked mock mode.

## Validation evidence (2026-10-31)

- Full Crystal suite: 992 examples, zero failures/errors (legacy PostgreSQL and
  Redis fixtures plus control-plane PostgreSQL).
- Focused control-plane suite with freshly generated TLS/ACL Redis: 49 examples,
  zero failures/errors, including actual SDK storage reads, redaction, empty
  configured queue pause, DLQ revision conflicts and recovery-marker replay.
- Frontend unit suite: 298 passed. Unit tests use their own TypeScript config so
  a preceding SaaS Nuxt preparation cannot redirect legacy module imports.
- Eight persisted Chromium scenarios passed, including viewer navigation,
  unchanged idempotent submission retries and discarded cross-environment
  responses; automated WCAG checks reported zero violations.
- Nuxt SaaS type checking and static `/ui/` generation passed; OpenAPI 3.1 validates
  all 22 documented operations. Crystal formatting passes.
- Populated viewer screenshots were captured through the real authenticated API
  and isolated TLS Redis; switching to the empty staging database cleared the
  production records. No production customer data or credentials were used.

## Paid self-hosted requirement

Self-hosted deployments now use mandatory shared SaaS login and Stripe-backed
license checks in the shipped entrypoint. See [paid self-hosted deployment](paid-self-hosted.md)
for enforcement, configuration and validation boundaries. SaaS user membership and
a paid license are separate requirements; neither local credentials nor the
navigation layout can bypass them.

## Original navigation parity

The sidebar preserves the original 15 destinations and ordering: Overview,
Workflows, Worker builds, Workflow archive, Queues, Jobs, Dead letters, Workers,
Alerts, Schedules, Workflow schedules, Access, Audit, Security and Settings.
Every destination now has a tenant-safe implementation; none routes to legacy
global APIs. The self-hosted original pages remain in place. Page availability
does not imply legacy feature parity: the workflow views below are read-only.

## Complete SaaS navigation

All fifteen original destinations now route to tenant-safe `/v1` APIs. No sidebar
entry is a pending placeholder and no SaaS page calls the legacy `/api/v1` engine
singleton. The following additions complete the former eight-page backlog:

| Page | Behavior and authorization |
|---|---|
| Worker builds | Viewer-readable native compatibility sets, pinned runs, live workers and activity backlog. Read-only; promotion, retirement and re-pinning remain worker-side operations. |
| Workflow archive | Viewer-readable **published archive metadata**, newest first. No access to worker-local files, archived payloads, replay, or optional customer PostgreSQL history. |
| Workflow schedules | Viewer-readable native JoobQ Pro recurring workflow definitions, pause status and last/next-run metadata. Customer workers retain schedule execution and mutation. |
| Alerts | Everyone can read rules for an accessible environment. Operators/admins create, enable/disable and delete revision-checked threshold rules. Observations are persisted in control-plane PostgreSQL. |
| Access | Organization admins add **existing active SaaS accounts**, change roles and remove members. No implicit account creation, email invitation, or domain-based tenancy. Own membership is protected; changes are serialized and audited. Removal revokes organization tokens and licensed sessions without removing other memberships. |
| Audit | Operators/admins inspect paginated organization operation/security records. No payloads, passwords, tokens or encrypted credentials are exposed. |
| Security | Everyone can inspect shared-login policy and their own token metadata; admins can inspect organization tokens, issue their own 30-day organization/environment token and revoke tokens. Issued secrets appear once and are cleared on navigation or scope changes. |
| Settings | Everyone can read workspace/environment metadata. Admins edit display names and explicitly enable/disable environments with compare-and-swap revisions. Slugs and encrypted credentials are not editable through this endpoint. |

Environment-restricted credentials cannot use organization-wide management
endpoints. They can still inspect their authorized engine pages. Viewers see
explicit permission states for Access/Audit rather than a blank page. All writes
use CSRF-protected browser requests or bearer authorization, bounded JSON bodies,
shared rate limiting and parameterized SQL.

### Native workflow reads

Workflow schedule reads use `joobq_pro:wf:sched:all`, `sched:cfg`, and `sched:st:*`.
Inputs, notes and search-attribute values are excluded from the response. Build
reads use `builds:known`, `builds:sets`, `builds:pinned:*`, `builds:workers:*` and
`wf_activities~*`. Heartbeats older than ten seconds are excluded. Build listing
uses SSCAN (a weakly consistent registry traversal, never a keyspace scan), an
opaque `next_cursor` and at most 512 compact-set members per call. Other engine
pages retain 25-record pagination. Concurrent build-registry changes can repeat
or omit entries during traversal; refresh restarts it. Build readers need SSCAN,
SCARD, ZCOUNT and TIME in addition to the existing GET/HGET/ZRANGE/LLEN commands.

### Publish archive metadata

Remote SaaS cannot list customer-local FileArchive directories. Publish a small
metadata record **after** a successful durable archive write, in the customer
process responsible for archiving:

```crystal
require "joobqui/operations_publisher"

run = archive.write(run_id, state, events)
JoobQUI::OperationsPublisher.publish_archived(redis, run)
# After a successful deletion from the authoritative archive:
if archive.delete(run_id)
  JoobQUI::OperationsPublisher.remove_archived(redis, run_id)
end
```

The publisher accepts the engine's ArchivedRun interface, excludes event/state
payloads, and atomically maintains `joobqui:archive:v1` plus a metadata key per run.
The directory keeps the newest 10,000 entries. Publisher ACLs require EVAL, SET,
GET, ZADD, ZRANGE, ZREM, ZCARD, ZREMRANGEBYRANK and DEL. Readers require no writes.
IDs are limited to 100 safe characters. Backfill existing archives in a bounded
customer-side job using the same publisher; never mount customer disks in SaaS.
An unpublished archive produces an explicit setup state, not invented history.

### Alert evaluation and freshness

The application maintenance worker elects one PostgreSQL advisory-lock leader
per batch and evaluates eight rules concurrently each minute. Each instance
advances a bounded registry cursor; existing Redis connection and checkout budgets
apply. Each environment accepts up to 32 rules. Rules compare a current backlog
or a cumulative engine counter against `>= threshold`; they are **not** rates or
windowed aggregates. Large fleets may take multiple ticks to revisit a rule.

Healthy, firing, disabled and unverified observations carry their actual database
observation time. Settings edits clear obsolete observations; a concurrent result
cannot overwrite a newer rule revision. Disabled or unreachable environments
produce unverified evidence, never healthy. Transitions are audited. The UI marks
observations older than two minutes stale. Refresh reads stored observations;
it does not force a new Redis sample. This release provides in-console threshold
monitoring, with no email/webhook delivery or notification-channel configuration.

### Upgrade

Run the one-shot `migrate` command before rolling out replicas. Version
`20261031000007` expands existing organizations, environments, tokens and alert
rules without destructive changes. Existing tokens receive opaque metadata IDs;
their hashes, expiry and validity remain unchanged. Application rollback retains
the expanded schema. See the deployment guide for backup/restore commands.

### Grid interaction and uncertain operations

Use arrow keys to select rows; Enter opens payload details. The inline action
column appears on hover/focus. Cmd/Ctrl+K exposes contextual actions for an
operator/admin's selected queue, schedule or dead-letter member. `jobs <term>`
filters the currently fetched Jobs page; use queue/state filters and pagination
for other records. It is not a global Redis search.

Pause/resume and redrive update the visible view while awaiting acknowledgment.
A definite rejection restores the last observation. If the response is lost,
**Unconfirmed** means the operation may have executed: refresh queue/schedule
state to reconcile, or retry a DLQ request with **Retry same request**. Redrive
retains the same idempotency key and member revision. Do not infer success from
a temporarily empty optimistic view. Changing organization/environment clears
pending UI state and rejects late responses.

Workflow **Execution list** reads actual metadata/history. **Dependency explorer**
requires worker-published dependency observations; missing publication is explicit.
The original demo remains available for evaluation. The demo graph is read-only, clearly labeled, and has an
accessible step list plus node inspector; no synthetic graph replaces live data.

### Live dependency observations (worker publisher v1)

Live dependency inspection is now available when a customer worker publishes its
exact pinned definition and current state. Include the versioned
`src/joobqui/workflow_publisher.cr` helper in the worker build. After processing a
run, pass the engine's current Definition and State to:

```crystal
require "joobqui/workflow_publisher"
JoobQUI::WorkflowPublisher.publish(connection, definition, state)
```

Use the already materialized post-processing state; keep publication off the
critical execution path and retry boundedly when it returns false (the engine
sequence changed). Periodically refresh active/waiting runs, including quiet
signal waits, at least once per minute. The customer controls this hook; deploying
JoobQUI does not modify remote workers. Publication validates the definition,
pins its hash, and exports only dependency IDs, kinds, step status, coarse duration,
layout, event sequence and observation time. Inputs, outputs, errors, signal values,
compensations and update payloads are excluded. Definitions with over 200 steps,
1,000 dependencies or 20 dependencies per step are refused. The projection is
limited to 128 KiB and expires after seven days without publication.

Publisher ACLs require EVAL, HGET, STRLEN, GET and SET for
`joobq_pro:wf:meta:*` and `joobqui:workflow:run:v1:*`. Console readers need EVAL,
STRLEN, GET and HGET on these keys in addition to the existing operations ACLs.
No keyspace scans or workflow replay occur in the control plane. The read-only
`GET /v1/environments/{env}/workflow-graph?id={run}` endpoint uses the same
membership/token/environment authorization, pool budgets and shared throttling
as other operations. Missing publication is explicit; a changed definition is
refused; an advanced engine sequence marks the observation stale.

Select **Dependency explorer** and an execution to view the live graph and paged,
redacted Redis history (25 events per page). Polling runs every 15 seconds while
visible. An observation older than two minutes, an engine sequence mismatch, or
a read failure is visibly stale/unverified. A failed read retains prior evidence;
changing environment or execution clears old details and aborts pending requests.
The read timestamps and worker timestamps refer to different observations, not
a distributed atomic snapshot of graph and history. Archived/deleted runs and
expired projections require republishing; optional durable customer PostgreSQL
history remains outside this integration.

Compatibility note: publication also checks the native run metadata's definition
pin. If an SDK definition migration leaves that metadata pin behind the
materialized state, publication is refused rather than displaying a guessed graph.
Keep the prior observation visibly stale until the worker/SDK reconciles its pin.
Conditional, gated and skipped steps remain part of the published topology;
compensation and update subgraphs are not synthesized by this v1 projection.
