# JoobQUI V1 release validation

The release is a single non-root OCI image with a Crystal/Azu API and prebuilt
Nuxt SPA. PostgreSQL is mandatory. Customer workers/Redis and optional workflow
history are outside the deployment. The original self-hosted app remains separate.

See [operations](control-plane-operations.md) for install, bootstrap, migrations,
credentials, upgrade, rollback and recovery commands. [Preview screenshots](previews/README.md)
show explicitly marked synthetic fixtures.

CI definitions cover locked builds, OpenAPI validation, Crystal/TLS integration,
frontend unit/type checks, browser accessibility/isolation, Compose startup,
two replicas, shared throttling/revocation and tagged-image publication. The
integration artifact and private-network test policy never enter the production
image.

Local validation evidence is recorded below after the final image and recovery
exercises. Remote publication is performed by the reviewed tagged CI build.

## Validated locally — 2026-10-31

- Crystal regression suite: **994 examples, zero failures/errors/pending**.
- Focused PostgreSQL/TLS suite: **43 examples**, also run as a compiled integration
  artifact on the Compose network with an isolated integration database.
- Frontend: **298 unit tests**, SaaS and self-hosted type checks, static SaaS build
  and preserved self-hosted production build passed.
- Three persisted Playwright scenarios passed: explicit demo/themes/graph/mobile,
  visible live failures, and environment-switch cancellation/late-response refusal.
- Actual production-image screenshots and Chromium/axe checks passed for dark and
  light dashboards, workflow inspection and mobile, with **zero automated WCAG
  violations and zero browser page errors** in those views.
- Actual browser login verified Secure/HttpOnly/SameSite=Strict cookies, direct
  nested SPA navigation, live-history unavailability, private-Redis refusal,
  clearing failed form secrets, and logout without revoking automation access.
- Two production HTTP replicas passed shared throttling and browser/source
  revocation checks. Restart preserved sessions and readiness. The integration
  artifact passed real TLS onboarding, admission, replay, rotation and lock tests.
- PostgreSQL custom-format backup restored into an isolated database. A known
  sealed fixture decrypted with the retained key ring, survived key rotation,
  and failed safely when its new key was absent. The isolated restore was removed.
- Rollback to `joobqui:phase3` passed against the expanded schema, followed by
  forward deployment to the final image. No destructive down-migration ran.
- OpenAPI 3.1 validator passed all **11 operations**; formatting, Compose
  configuration and whitespace checks passed.

Validated production image: `joobqui:phase4`, approximately **48.5 MiB**, non-root:

```
sha256:d6d8f7fbc21d171aa31f6b8c62bc3e8801b57aa4fc545137b39b8c81acf67a36
```

The workspace serves it on port 4000, with the console at `/ui/` and explicit demo
at `/ui/?demo=1`. The development preview also remains on port 3100.

Workflow fixtures are synthetic and explicitly marked. Live durable workflow
history, organization SSO configuration, private Redis networking, Cluster and
Sentinel remain outside V1. Tagged GHCR publication is configured in CI and was
not performed from this workspace.

## Paid self-hosted and shared login milestone

The licensed entrypoint uses SaaS-only authentication and independent paid
entitlement checks. Local passwords and legacy tokens cannot authorize operations.
RS256 assertions use an embedded vendor public key ring, request-nonce/token/issuer
binding and a signed live/test-mode policy. Release CI rejects missing trust and
known test material. Instance and vendor-key rotation are documented in
[paid self-hosted operations](paid-self-hosted.md).

Local verification includes the actual non-root, Node-free self-hosted image,
missing-configuration refusal, one-shot migrations, protected operations/metrics/
streams, forged-session denial and static shared-sign-in hosting. Browser checks
cover shared login, one-time deployment secrets and unpaid authorization refusal.
PostgreSQL tests exercise current roles, membership removal, source revocation,
PKCE replay, serialized billing updates and outage recovery.

Stripe API keys, recurring price and webhook configuration were not supplied in
this workspace. Real Stripe checkout/renewal remain an external activation check;
missing configuration fails closed. Local images are validation artifacts, not a
published release. The original sidebar remains visible, and the eight formerly pending tenant pages are now implemented; see the
[tenant operations guide](tenant-operations.md) for authorization and read-only boundaries.

## Eight-page tenant milestone

The eight formerly pending SaaS pages now use organization/environment-scoped
APIs. Worker builds, workflow archive metadata and workflow schedules are
read-only views; Access, Security, Settings and alert rules expose authorized
mutations with audit records. This is page completion, not full legacy feature
parity or outbound alert delivery. All original navigation entries are enabled.

Validation: 1,016 backend examples, 68 PostgreSQL/TLS examples, 298 frontend tests,
frontend type checking, 50 OpenAPI 3.1 operations and 16 production-image browser
scenarios (including WCAG checks on every new page). A separate live API smoke
check verified password login, viewer/operator/admin boundaries, revision
conflicts, once-only token issuance, shared revocation, removed-member denial,
audit listing and empty-body DELETE logout. No real Stripe credentials were used.

Run one-shot migration `20261031000007` before the application rollout. The
locally built `joobqui:tenant-pages` image includes the API and prebuilt SPA and
is serving the local preview. No public image or Git release was published.
See [screenshots](previews/README.md#eight-completed-tenant-pages) and
[operating boundaries](tenant-operations.md#complete-saas-navigation).

## Live workflow and release-candidate follow-up

Live DAG support now consumes a versioned customer-side projection from
`JoobQUI::WorkflowPublisher`, pinned to the engine definition hash and sequence.
The customer installs the publication hook; existing workers are never changed
remotely by the console. Live step inspection, paged redacted history, 15-second
visible-page polling, stale evidence and environment/run cancellation replace the
prior demo-only limitation. Deterministic demo mode stays explicitly labeled.
See [worker integration and ACLs](tenant-operations.md#live-dependency-observations-worker-publisher-v1).

Release validation now includes a CI backup/restore/key-recovery exercise through
the isolated integration image. `scripts/rollback-smoke.py` verifies a supplied
previous image and always restores the candidate. Neither script performs a down
migration. Production still has only PostgreSQL as a mandatory service and
contains no recovery executable, private-fixture routing or worker process.

The paid self-hosted image was checked again: non-root/read-only execution,
Node-free runtime, migrations, shared-login page, legacy credential refusal and
issuer-outage refusal passed. PostgreSQL/TLS integration checks include exact
publication pins, stale observations, malformed/cyclic graphs, membership changes,
revocation, shared throttling, licensing and credential rotation.

External release blockers remain explicit: real Stripe activation requires the
operator's billing configuration and production vendor key trust; GitHub API
requests in this workspace currently return Forbidden. No public release/tag or
real payment verification is claimed by these local tests.

Validated candidate: `joobqui:live-workflows-rc`, UID 10001, Node-free,
approximately 49.7 MiB. Its immutable local image ID is:

```
sha256:ae6c4d0446c4dc1c5e1f514bf7d0f998b55feab69af0157d17b5548cfa56f7d3
```

- 306 frontend unit tests, type checking and static production generation passed.
- All 31 final production-image browser scenarios passed, including live graph
  contracts, history pagination, stale evidence, cancellation, dark/light/mobile
  accessibility and the existing tenant operations.
- 69 PostgreSQL/TLS examples passed both in the development toolchain and the
  separately compiled Compose integration artifact (four Crystal workers).
- Reference Compose passed bootstrap, two HTTP replicas, shared throttling and
  revocation, TLS onboarding/admission/replay, credential rotation, restart and
  readiness. Private fixtures were removed after the exercise.
- The new CI recovery script passed custom-format backup/isolated restore,
  retained-key recovery, credential-key rotation and missing-key refusal.
- Application rollback to `joobqui:azu-grid-dag-preview` and forward deployment
  to the candidate passed with a current schema and direct `/ui/workflows` access.
- OpenAPI 3.1 validation passed all 51 documented operations; Crystal formatting,
  Compose configuration, Python compilation and whitespace checks passed.

No database migration is introduced by the live workflow projection. The
workspace now runs this candidate on port 4000. The full legacy regression run
uses a newly created database, separate from the control-plane integration
fixtures; old shared fixture data must not be used for destructive legacy tests.

The final clean-database legacy regression run passed **973 examples, zero
failures/errors/pending**. Its temporary database was removed after completion.
The 69 control-plane PostgreSQL/TLS examples run separately with explicit fixture
configuration, rather than silently skipping those integrations.

## Native CQL migration transition

SaaS and licensed self-hosted schema changes now use native CQL migration classes
and `cql_schema_migrations`. The transition imports old versions without replay,
keeps the original advisory-lock coordination and mirrors successful versions
for compatible-image rollback. Schema bootstrap through `JOOBQ_DB.build` and the
custom registration/SQL-script runners have been removed. See
[CQL procedures and validation](migrations.md).

Local checks passed: 974 legacy regression examples, 74 PostgreSQL/TLS examples,
18 focused migration examples, native/production builds, read-only migration and
doctor, existing-database identity/ciphertext preservation, and old/new image
rollback/readiness. Historical SQL snapshots are test fixtures, not production
migration sources. Release deployments must run the one-shot migration before
new replicas because readiness now requires the complete CQL migration profile.
