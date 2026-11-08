---
description: >-
  Creator architecture and runbook for the paid self-hosted licensing and
  entitlement engine — Stripe billing webhooks, deployment origin binding, and
  Licensing::LicensedGate.
icon: key
---

# 🔑 Self-Hosted Licensing & Entitlement Engine (`LicensedGate`)

Self-hosted operational access requires **a paid organization license**, which the
server obtains itself: an organization admin chooses **Sign in with JoobQ** on the
server's setup page and the portal enrolls it (no licence key is copied or pasted).
Members of the organization then sign in with **Sign in with JoobQ** (their portal
role); local accounts on the server keep working beside it.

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

1. Sign in to the portal as the organization's administrator, open **Deployments &
   licensing** and use **Purchase license**. Checkout and billing management stay
   on Stripe-hosted HTTPS pages. Repeated initial checkout attempts share a
   server-derived Stripe idempotency key; the client cannot substitute a price or
   customer identifier. An active login by itself never grants a paid license.
2. Start the self-hosted image with a volume at `/data`. With no licence it prints
   a one-time setup code and serves its setup page (plain HTTP: a TLS proxy goes
   in front).
3. On the setup page the admin enters the code and the server's public HTTPS
   origin and chooses **Sign in with JoobQ**. The server sends the browser to the
   portal's `/ui/connect` page with a PKCE challenge (S256) and a state value.
4. `/ui/connect` previews the enrollment with
   `GET /v1/licensing/enrollment?origin=` (admin; answers `eligible` and
   `reconnect`). Confirming calls `POST /v1/licensing/enrollments`
   `{origin, name, challenge, state}` (admin, audited as a critical action): the
   portal registers the origin as a deployment or, when the organization already
   has an active deployment at that origin, prepares a reconnect (new deployment
   credentials, applied only when the code is redeemed in step 5: a connect page
   that is never finished leaves the running server licensed; the code row keeps
   the pending secret's hash and the admin, and the rotation is audited as
   `license.deployment.rotate_secret` under that admin). It answers a
   `redirect_uri` of `<origin>/api/v1/license/connect/callback?code&state`. The
   server accepts that callback only from the browser that started the connect
   (a SameSite=Lax cookie set by `/api/v1/setup/connect`, matched with the state),
   so a state copied to a browser signed in to another organization is refused.
5. The server's callback exchanges the code over the back channel:
   `POST /v1/licensing/enrollments/token` `{code, code_verifier}` (public,
   rate-limited per client, single use, valid 60 seconds) answers
   `{license_key}`. The table `licensed_enrollment_codes` stores only the code's
   hash, and the licence is sealed under a key derived from the code, so a
   database read alone yields no licence.
6. The server keeps the licence in its encrypted settings file
   (`/data/joobqui.conf`), asks for Redis and PostgreSQL if the environment does
   not set them, and restarts into the console. It then checks in every 15
   minutes (`POST /v1/licensing/heartbeat`, rate-limited per deployment and
   client address, so calls with a wrong secret from elsewhere cannot use up the
   deployment's own check-ins).

`POST /v1/licensing/deployments` and `POST /v1/licensing/deployments/:id/rotate`
are still in the API, but the portal UI no longer uses them. A deployment can
disable itself with `POST /v1/licensing/self/disable` (Basic
`deployment_id:secret`); an organization admin disables one from the portal's
licensing page (only the organization's own deployments: another organization's
id answers `404 deployment_not_found` and revokes nothing). A deployment the
platform admin disabled (`POST /v1/platform/deployments/:id/disable`, recorded in
`licensed_deployments.platform_disabled_at`) stays disabled until the platform
enables it: registering or connecting its address again answers
`403 deployment_disabled`.

The platform routes (`/v1/platform/*`) need the platform admin in person: a
console session or their own personal token. A machine client they own or a
token scoped to an environment gets `403 forbidden_role`, whatever its owner.

```sh
docker compose -f deploy/selfhosted.compose.yml run --rm migrate
docker compose -f deploy/selfhosted.compose.yml --profile https up -d
docker compose -f deploy/selfhosted.compose.yml run --rm app ./joobqui version
```

Use the published tagged image, not the local development tag. CI builds and
publishes separate SaaS and licensed self-hosted images on release tags. The
self-hosted runtime contains Crystal and generated static assets, with no Node
server or private shard credentials. Settings accept secret files and reject
ambiguous direct-plus-file values. Back up the `/data` volume with the database:
it holds the licence and the secrets the server generated.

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

What the self-hosted server keeps, and why it cannot be moved to another
licence: it adopts a renewed licence (from a check-in, or from Redis after a
restart) only when it verifies against the compiled-in keys **and** names its own
organization, deployment and issuer, and (from Redis) is not older than the one
it holds. Redis (`joobqui:license:active_token:<deployment>`) holds only the
signed JWT; the deployment secret stays in the encrypted `/data` file, and a value
an older version stored with the secret is cut down at the next start. The
offline grace is measured on the process's monotonic clock, so setting the host
clock back does not extend it. A check-in the portal refuses (401 credentials
replaced, 402 unpaid, 403 disabled) also removes the delivered Pro key from Redis
and from the process at once.

What cannot be prevented for software the customer runs: a copy of `/data` (or
the settings file and its key) starts on another host with the same credentials.
The portal detects it: each check-in records an instance id (host and pid) and
the source address in `pro_usage_reports`, and `GET /v1/platform/pro-usage` flags
`instances_exceed_servers` and `multiple_networks` from the instances that
checked in within the last hour (an instance that restarted is not counted
again). Revoke by disabling the deployment, or have the customer reconnect it
(new credentials: every copy then gets 401 and stops being licensed).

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

To rotate an instance credential: sign in with JoobQ again from the server at
the same origin (the portal reconnects it with new credentials once the server
has redeemed its code). To disconnect a
server, an organization admin disables it on the portal's licensing page. Other deployments and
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
