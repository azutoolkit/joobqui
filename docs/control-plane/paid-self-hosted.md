---
description: >-
  Creator architecture and runbook for the paid self-hosted licensing and
  entitlement engine — Stripe billing webhooks, deployment origin binding, and
  Licensing::LicensedGate.
icon: key
---

# 🔑 Self-Hosted Licensing & Entitlement Engine (`LicensedGate`)

Self-hosted operational access requires **both a SaaS user identity and a paid
organization license**. Every user signs in through JoobQUI SaaS. Local passwords,
old session cookies and legacy environment/database API tokens cannot authorize
the shipped self-hosted server. The original operational navigation is retained.

Stripe subscriptions determine paid eligibility. The SaaS process never hosts
customer Redis or workers, and Stripe keys never reach the browser or self-hosted
installation. The self-hosted backend receives a deployment-specific credential.

## SaaS operator setup

1. Create a recurring, card-paid Stripe price for your self-hosted product. V1
   requires a positive paid invoice for the configured price and period; trials,
   incomplete/past-due subscriptions and zero-dollar invoices do not grant access.
2. Store the Stripe API key and webhook signing secret in ignored secret files:
   `secrets/stripe_secret_key` and `secrets/stripe_webhook_secret`. Keep their parent
   directory private; injected Docker secret files must be readable by UID 10001.
   Do not place these values in Git, frontend runtime settings, command arguments
   or screenshots.
3. Configure these nonsecret settings in `.env`:

```dotenv
JOOBQUI_IMAGE=ghcr.io/YOUR_ORGANIZATION/joobqui:YOUR_RELEASE
JOOBQUI_PUBLIC_ORIGIN=https://console.example.com
JOOBQUI_STRIPE_SELF_HOSTED_PRICE=price_YOUR_RECURRING_PRICE
JOOBQUI_STRIPE_LIVE_MODE=true
JOOBQUI_SELF_HOSTED_MAX_DEPLOYMENTS=1
```

Use `JOOBQUI_STRIPE_LIVE_MODE=false` with Stripe test keys and test prices during
acceptance. Test-mode evidence never grants a live-mode license. The deployment
limit is server configured (1 by default, 1–100); application replicas sharing an
origin and instance credential count as one deployment.

Register a Stripe webhook at
`https://console.example.com/billing/stripe/webhook`, subscribing to:

- `customer.subscription.created`, `customer.subscription.updated`,
  `customer.subscription.deleted`;
- `invoice.paid`, `invoice.payment_failed`;
- `charge.refunded`, `charge.dispute.created`.

Signatures are checked against the **original bounded body**, accept rotated v1
signatures, and reject timestamps outside five minutes. Event IDs are recorded
transactionally. The service retrieves canonical Stripe state rather than
trusting an event's possibly stale status. A different configured product, failed
charge, full refund or disputed current charge cannot grant access. Historical
refund events reconcile the current subscription, so an unrelated old invoice
cannot blindly overwrite the new paid state.

```sh
docker compose -f compose.yml -f deploy/compose.billing.yml run --rm migrate
docker compose -f compose.yml -f deploy/compose.billing.yml run --rm app doctor
docker compose -f compose.yml -f deploy/compose.billing.yml --profile https up -d
```

Without billing configuration, monitoring still runs, but purchase, deployment
registration and license authorization return `billing_not_configured`; they do
not grant a free self-hosted license. Partial billing configuration fails startup.
`doctor` validates configuration and PostgreSQL; it does not charge Stripe or
claim to have tested a real checkout.

## Accounts and membership

Use the existing `bootstrap` command for an organization's first administrator.
Its account identifier is preserved. SaaS users can sign in with email/password
or the existing administrator-issued credential flow. Password sign-in uses
PostgreSQL shared throttling, requires an active verified account, and refuses an
account with an existing MFA requirement rather than bypassing that factor.
There is no organization-specific identity-provider configuration in this V1.

Until the SaaS Access page is migrated, the deployment operator can explicitly add
a member to an existing organization. Set `JOOBQUI_BOOTSTRAP_PASSWORD_FILE` for a
new account; existing accounts keep their password:

```sh
docker compose run --rm \
  -v "$PWD/secrets/new_member_password:/run/new-member:ro" \
  -e JOOBQUI_BOOTSTRAP_PASSWORD_FILE=/run/new-member \
  app member-add ORGANIZATION_UUID person@example.com username viewer
```

Roles are `viewer`, `operator`, or `admin`. Membership is explicit; email domains
never determine ownership. Only the SaaS deployment operator with database access
can run this command; it is not a self-hosted administrator password-reset API.

For support recovery, an operator can reset a SaaS password from a secret file.
This revokes that account's existing SaaS and licensed access tokens and records
an audit event:

```sh
docker compose run --rm \
  -v "$PWD/secrets/reset_password:/run/reset-password:ro" \
  -e JOOBQUI_RESET_PASSWORD_FILE=/run/reset-password \
  app account-password ACCOUNT_ID
```

## Customer purchase and deployment activation

1. Sign in to the SaaS console as the organization's administrator.
2. Open **Self-hosted licenses** and use **Purchase license**. Checkout and billing
   management stay on Stripe-hosted HTTPS pages. Repeated initial checkout
   attempts share a server-derived Stripe idempotency key; the client cannot
   substitute a price or customer identifier.
3. After Stripe confirms the payment, refresh the license view. An active login
   by itself never grants a paid license.
4. Register the exact deployment HTTPS origin, for example
   `https://queues.example.com`. Paths, queries and embedded credentials are
   rejected; the callback is fixed to `/api/v1/saas/callback`.
5. Save the returned client secret immediately. Only its hash is stored in SaaS,
   and the plaintext is shown once. If the response was lost, revoke the listed
   deployment and register that origin again to generate a new credential.

Configure the licensed installation:

```dotenv
JOOBQUI_SELF_HOSTED_IMAGE=ghcr.io/YOUR_ORGANIZATION/joobqui-selfhosted:YOUR_RELEASE
JOOBQUI_SELF_HOSTED_PUBLIC_ORIGIN=https://queues.example.com
JOOBQUI_SELF_HOSTED_DOMAIN=queues.example.com
JOOBQUI_SAAS_ISSUER=https://console.example.com
JOOBQUI_SAAS_ORGANIZATION_ID=YOUR_ORGANIZATION_UUID
JOOBQUI_SAAS_CLIENT_ID=YOUR_DEPLOYMENT_UUID
```

The reference file `deploy/selfhosted.compose.yml` reads these secret files from
`secrets/`: `selfhosted_postgres_password`, `selfhosted_database_url`,
`selfhosted_session_secret`, `selfhosted_redis_url`, and `saas_client_secret`.
The database URL addresses that Compose project's `postgres` service. The Redis
URL addresses **customer-operated Redis**; the deployment starts no queue service
or customer worker. Generate a strong session secret as described in the existing
self-hosted operator guide. Keep the parent directory private and secret files
readable by the non-root application user.

```sh
docker compose -f deploy/selfhosted.compose.yml run --rm migrate
docker compose -f deploy/selfhosted.compose.yml --profile https up -d
docker compose -f deploy/selfhosted.compose.yml run --rm app ./joobqui version
```

Use the published tagged image, not the local development tag. CI builds and
publishes separate SaaS and licensed self-hosted images on release tags. The
self-hosted runtime contains Crystal and generated static assets, with no Node
server or private shard credentials. Settings accept secret files and reject
ambiguous direct-plus-file values.

## Shared sign-in and enforcement

The private deployment uses a first-party authorization-code flow with S256 PKCE,
exact callback binding, encrypted HttpOnly state, and explicit user consent in
SaaS. Codes expire after 60 seconds and are consumed once. It is not an OpenID
Connect discovery service and makes no claim to issue third-party OIDC ID tokens.

The backend exchanges a code using its private deployment credential and receives
an opaque access token. Only token hashes are kept in PostgreSQL. Its identity
comes from the current SaaS organization membership; a SaaS numeric account ID
is never assumed to be the same as an unrelated local account ID. Access tokens
last at most an hour, and authorization also ends when the source browser session
or paid period expires.

Self-hosted introspection uses verified HTTPS, bounded response sizes, eight
concurrent outbound requests, a one-second capacity wait and an eight-second
whole-request deadline. Positive identity checks are cached for **five seconds**;
expired cache entries are never used after an outage. Shared-role changes,
revoked source sessions, disabled deployments and verified payment revocations
are checked again. Streams use a five-second liveness check, so a cached change
normally reaches a live stream within ten seconds. If a webhook is missing,
canonical Stripe reconciliation occurs after the one-minute evidence interval.
There is no indefinite offline grace or production bypass switch.

The gate covers operational APIs, exports, metrics and WebSockets. Local user,
token, password-reset and MFA mutation endpoints are closed, including to local
administrators. Access and Security pages explain central ownership instead of
offering local controls that would fail. Health, sign-in policy and sign-in
recovery remain reachable. License failure does not delete jobs or stop external
customer workers. Local logout clears its cookie and attempts token revocation;
SaaS logout/source revocation is independently authoritative.

## Upgrade, renewal and recovery

Run migrations before upgrading SaaS replicas. The schema changes only add tables
and missing account-policy columns; existing account IDs and enabled MFA flags
remain intact. Keep the previous image for rollback and do not automatically run
destructive down-migrations. Rolling back to an old **unlicensed self-hosted**
image would bypass the new product policy and is not a supported licensed rollback.

Renewals update the paid-through period. Cancellation at period end remains valid
only through the paid period; a canceled, unpaid or disputed canonical
subscription does not authorize access. Register/revoke/authorize actions and
entitlement changes are audited without connection URLs, passwords or tokens.

To rotate an instance credential: revoke the deployment in SaaS, register that
origin again, replace the private secret on every replica, and restart them.
Old issued access tokens are revoked; users sign in again. Other deployments and
customer workers are unaffected. Rotating the Stripe webhook secret can use
Stripe's signature overlap window while application replicas roll.

Back up PostgreSQL and the SaaS encryption key ring as before. Keep Stripe API
credentials and self-hosted instance secret files in your secret manager. After a
security-sensitive database restore, the operator may invalidate all restored
browser and license sessions before reopening access:

```sh
docker compose run --rm app sessions-revoke-all
```

This deliberately revokes all sessions and records organization audit events;
users then sign in again. Stripe remains the source of truth for payment evidence.
Proxy access logs must redact callback query strings and authorization headers;
the application's licensed request logger never logs these values.

## Validation boundary

The implementation has protocol, PostgreSQL, role, state, revocation, payment
classification and browser tests. A test-only bridge completes the real issuer
endpoints and self-hosted gate, including payment loss and recovery. No fixture
mode or fake payment provider is available in a production entrypoint.

Local release validation passed: 1,007 backend examples, 58 control-plane
examples against real TLS/ACL Redis and PostgreSQL, 298 frontend tests, both
frontend type checks, 11 browser scenarios against the production SaaS image,
and the 34-operation OpenAPI 3.1 contract. Browser
payment-provider responses are fixtures; the actual password-login/session smoke
check uses the running API and PostgreSQL.

To repeat the licensed-image smoke check, provision **disposable** PostgreSQL and
Redis fixtures on a Docker network and put their URLs in local secret files.
The command runs migrations on that database, starts a non-root/read-only
container, checks pinned live-mode trust and rejects legacy credentials:

```sh
python3 scripts/smoke-licensed-selfhost.py \
  --image joobqui:selfhosted-licensed --network YOUR_FIXTURE_NETWORK \
  --database-url-file /path/to/disposable_database_url \
  --redis-url-file /path/to/disposable_redis_url
```

**Real Stripe test-mode checkout and renewal still require operator-supplied
Stripe test credentials, the recurring price and webhook endpoint.** No Stripe
credentials were configured in the implementation workspace, so those external
account exercises must be completed before charging customers. Missing credentials
fail closed; they never simulate a successful payment.

## Identity signing trust and release configuration

Self-hosted deployments verify OIDC ID tokens and access tokens against the
configured `JOOBQUI_AUTH_PUBLIC_KEYS` / `JOOBQUI_AUTH_PUBLIC_KEYS_FILE` ring and
`JOOBQUI_AUTH_ISSUER`. Generate the Authly signing key and public key ring on the
operator's trusted machine/secret-manager workflow:

```sh
python3 scripts/init-authly-signing.py --directory secrets/authly --key-id identity-v1
```

The helper refuses overwrites and never prints the private key. Store
`secrets/authly/signing_key.pem` as the SaaS `JOOBQUI_AUTH_SIGNING_KEY_FILE`
secret, `secrets/authly/public_keys.json` as `JOOBQUI_AUTH_PUBLIC_KEYS_FILE`, and
set `JOOBQUI_AUTH_KEY_ID=identity-v1` (see `deploy/compose.authly.yml`). Protect
and back up this key separately from customer Redis credentials.

For a reviewed self-hosted image build:

```sh
docker build -f Dockerfile.selfhosted \
  --secret id=github_token,env=GITHUB_TOKEN \
  -t joobqui-selfhosted:YOUR_RELEASE .
```

For signing-key rotation, first distribute a public key ring containing both old
and new key IDs (`JOOBQUI_AUTH_PUBLIC_KEYS_FILE`), then switch the SaaS active
signing key and `JOOBQUI_AUTH_KEY_ID`, and retire the old public key after issued
tokens have expired. TLS certificate renewal is independent of these keys and
requires no application rebuild.
