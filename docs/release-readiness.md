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
