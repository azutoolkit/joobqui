# Deploying the JoobQUI Control Plane (License & Deployment Portal)

> **Audience:** Platform Creator / Operator (`joobqui-control-plane` / `Dockerfile`).
> This guide is private to the Control Plane operator. Self-hosted customers deploy `joobqui-selfhosted` (`Dockerfile.selfhosted`).

---

## 1. Architecture Overview

The **Control Plane** (`bin/joobqui-control-plane`, built from `src/control.cr` and `Dockerfile`) is a stateless Crystal + Azu web service backed by **PostgreSQL** (no Redis required). It provides:
- **Customer Self-Service License Portal (`/ui/`)**: Organization sign-up (`POST /auth/signup`, closed with `403 sign_up_closed` unless `JOOBQUI_SIGNUP_POLICY=open`), Stripe seat-tier checkout & billing portal (`Starter`, `Team`, `Enterprise`), and the **Sign in with JoobQ** enrollment of self-hosted servers (`/ui/connect`): an organization admin confirms the connection, the portal registers the server's origin as a deployment (or reconnects an active one at that origin) and hands the server a one-time code that it exchanges for its Smart License Key (`jq_lic_<jwt>.<secret>`) over the back channel. Customers never copy a key.
- **Deployment Heartbeat & Auto-Renewal (`POST /v1/licensing/heartbeat`)**: Authenticates customer self-hosted deployments via Basic Auth (`deployment_id:secret`), records seat/version telemetry, and returns renewed RS256-signed Smart License Keys.
- **Self-hosted enrollment (`/v1/licensing/enrollment*`)**: `GET /v1/licensing/enrollment?origin=` (admin; preview: `eligible`, `reconnect`), `POST /v1/licensing/enrollments` `{origin, name, challenge, state}` (admin, audited as critical; register-or-reconnect, answers the `redirect_uri` `<origin>/api/v1/license/connect/callback?code&state`), `POST /v1/licensing/enrollments/token` `{code, code_verifier}` (public, rate-limited per client, single use, 60 s, S256 PKCE; answers `{license_key}`), and `POST /v1/licensing/self/disable` (Basic `deployment_id:secret`: a deployment disables itself). The `licensed_enrollment_codes` table holds only each code's hash; the licence is sealed under a key derived from the code. `POST /v1/licensing/deployments` and `/rotate` remain in the API but the portal UI no longer calls them.
- **Platform Creator Console (`/ui/platform` & `/v1/platform/*`)**: Global visibility and manual license overrides across all customer organizations and connected self-hosted deployments.

---

## 2. Generate Cryptographic Keys & Secrets

Before first deployment, generate the Control Plane's encryption key ring and RS256 signing keypair (used by Authly and Smart License Token minting):

```bash
mkdir -p secrets && chmod 700 secrets

# 1. Control Plane secret box key ring (id:base64_32_byte_key)
printf "k1:%s\n" "$(openssl rand -base64 32)" > secrets/encryption_keys

# 2. MFA & notification secret box key (32-byte hex)
openssl rand -hex 32 > secrets/secrets_key

# 3. 2048-bit (or 4096-bit) RSA signing keypair for Authly & Smart License Tokens (jq_lic_...)
openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 -out secrets/auth_signing.pem
openssl pkey -in secrets/auth_signing.pem -pubout -out secrets/auth_public.pem

# 4. Format the public key ring JSON: {"k2026": "-----BEGIN PUBLIC KEY-----\n..."}
python3 -c 'import json; print(json.dumps({"k2026": open("secrets/auth_public.pem").read()}))' > secrets/auth_public_keys.json
```

---

## 3. Environment Variables Reference

Every secret variable supports reading from a file via `<NAME>_FILE` (e.g., `DATABASE_URL_FILE`, `JOOBQUI_ENCRYPTION_KEYS_FILE`, `JOOBQUI_AUTH_SIGNING_KEY_FILE`, `JOOBQUI_STRIPE_SECRET_KEY_FILE`). Do not set both `<NAME>` and `<NAME>_FILE` simultaneously.

### Required Core & Identity Variables

| Variable | Description / Example |
| :--- | :--- |
| `DATABASE_URL` (or `DATABASE_URL_FILE`) | PostgreSQL connection URI (`postgres://user:pass@host:5432/joobqui_control`) |
| `JOOBQUI_ENCRYPTION_KEYS` (or `_FILE`) | Active secret box key ring, e.g. `k1:<base64-32-bytes>` |
| `JOOBQUI_SECRETS_KEY` (or `_FILE`) | 64-char hex key sealing TOTP MFA factors |
| `JOOBQUI_PUBLIC_ORIGIN` | Public HTTPS origin of the Control Plane, e.g. `https://portal.joobqui.com` |
| `JOOBQUI_AUTH_MODE` | Set to `authly` |
| `JOOBQUI_AUTH_ISSUER` | Same HTTPS origin as `JOOBQUI_PUBLIC_ORIGIN`, e.g. `https://portal.joobqui.com` |
| `JOOBQUI_AUTH_KEY_ID` | Key ID matching the active entry in `JOOBQUI_AUTH_PUBLIC_KEYS`, e.g. `k2026` |
| `JOOBQUI_AUTH_SIGNING_KEY` (or `_FILE`) | RSA private key PEM (`-----BEGIN PRIVATE KEY-----...`) |
| `JOOBQUI_AUTH_PUBLIC_KEYS` (or `_FILE`) | JSON map of key IDs to RSA public key PEMs (`{"k2026":"-----BEGIN PUBLIC KEY-----..."}`) |

### Stripe Billing & Tier Variables (Required for Self-Service Checkout)

| Variable | Description / Example |
| :--- | :--- |
| `JOOBQUI_STRIPE_SECRET_KEY` (or `_FILE`) | Stripe secret or restricted API key (`sk_`/`rk_live_...` or `sk_`/`rk_test_...`); its mode must match `JOOBQUI_STRIPE_LIVE_MODE` |
| `JOOBQUI_STRIPE_WEBHOOK_SECRET` (or `_FILE`) | Stripe webhook signing secret (`whsec_...`) for `POST /billing/stripe/webhook` |
| `JOOBQUI_STRIPE_PRO_PRICE` | Stripe Price ID for the **Pro** plan (unlimited accounts, 1 production deployment, the Pro engine), sold through Checkout. One of this or the older Starter price is required |
| `JOOBQUI_STRIPE_PRO_ANNUAL_PRICE` | Optional. A further Pro price (annual): honoured when it arrives as a subscription, not offered at Checkout |
| `JOOBQUI_STRIPE_ENTERPRISE_PRICE` | Optional. Unset (the default): Enterprise is contact-sales and Checkout answers `422 tier_not_self_serve` for it |
| `JOOBQUI_STRIPE_ENTERPRISE_ANNUAL_PRICE` | Optional. A further Enterprise price (annual, as sales creates it): honoured when it arrives as a subscription |
| `JOOBQUI_STRIPE_STARTER_PRICE`, `JOOBQUI_STRIPE_TEAM_PRICE` | The retired plans' prices (Starter: 5 users, 1 deployment; Team: 25 users, 3 deployments, OIDC SSO). Keep them set while subscribers remain: they keep their plan; nothing new is sold with them |
| `JOOBQUI_STRIPE_LIVE_MODE` | `true` (default) or `false` (with `sk_test_`/`rk_test_` keys) |
| `JOOBQUI_BILLING_GRACE_DAYS` | `7` (0 to 30): a renewal that failed keeps the licence active this many days from the unpaid period's start |

`serve` and `doctor` refuse to start when Stripe is configured without Authly, when the key's mode disagrees with `JOOBQUI_STRIPE_LIVE_MODE`, when `JOOBQUI_AUTH_ISSUER` is not `JOOBQUI_PUBLIC_ORIGIN` (normalized), or when the Team price equals the Starter price. A tier without a price is never sold at another tier's price.

### Optional Runtime Variables

| Variable | Default | Description |
| :--- | :--- | :--- |
| `PORT` | `4000` | HTTP listener port |
| `HOST` | `0.0.0.0` | HTTP bind address |
| `JOOBQUI_DB_POOL_SIZE` | `20` | PostgreSQL connection pool size (`2..100`) |
| `JOOBQUI_SELF_HOSTED_MAX_DEPLOYMENTS` | `1` | Default fallback deployment limit |
| `JOOBQUI_MFA_REQUIRED_ROLES` | *(empty)* | Comma-separated roles requiring TOTP 2FA (e.g. `admin`) |
| `JOOBQUI_SIGNUP_POLICY` | `closed` | `open` lets customers sign up at `POST /auth/signup` (needs Authly and SMTP): the account stays unverified, with no licence, until the mailed link is followed; the answer is `202 {"verification":"sent"}` and no session |
| `JOOBQUI_CLIENT_IP_HEADER` | *(unset)* | Header the reverse proxy sets to the caller's address; sign-up, login and recovery rate limits key on it. Unset: the socket peer |

---

## 4. Building the Control Plane Image

Build the multi-stage production image using `Dockerfile` (which compiles `NUXT_CONTROL_PLANE=true` and `bin/joobqui-control-plane`):

```bash
# If azutoolkit/joobq-pro requires a GitHub token during shards install:
DOCKER_BUILDKIT=1 docker build \
  --secret id=github_token,env=GITHUB_TOKEN \
  -f Dockerfile \
  -t joobqui-control-plane:latest .
```

Or build the binary directly on a host with Crystal `>= 1.22.2` and Node `>= 22`:

```bash
(cd frontend && pnpm install --frozen-lockfile && NUXT_CONTROL_PLANE=true NUXT_APP_BASE_URL=/ui/ NUXT_PUBLIC_MOCK_MODE=false pnpm generate)
rm -rf public/ui && cp -R frontend/.output/public public/ui
shards build joobqui-control-plane --release
```

---

## 5. Database Migration & Platform Creator Bootstrap

### Step 1: Run Control Plane Migrations

```bash
docker run --rm \
  --env-file .env.control-plane \
  joobqui-control-plane:latest migrate
```

### Step 2: Verify Readiness (`doctor`)

```bash
docker run --rm \
  --env-file .env.control-plane \
  joobqui-control-plane:latest doctor
# Output: {"configuration":"valid","postgres":"reachable","schema":"current","billing":"configured"}
```

### Step 3: Bootstrap the Platform Creator Account

`bootstrap` creates your creator organization, provisions your administrator account with **`platform_admin = true`**, and grants an active `enterprise` license with `manual_override = true`:

```bash
docker run --rm \
  --env-file .env.control-plane \
  -e JOOBQUI_BOOTSTRAP_PASSWORD="YourStrongCreatorPassword123!" \
  joobqui-control-plane:latest \
  bootstrap platform "JoobQUI Platform" creator@yourdomain.com creator
```

---

## 6. Running in Production

### Option A: Docker / Docker Compose

```yaml
services:
  control-plane:
    image: joobqui-control-plane:latest
    restart: unless-stopped
    ports:
      - "4000:4000"
    environment:
      PORT: "4000"
      JOOBQUI_PUBLIC_ORIGIN: "https://portal.joobqui.com"
      JOOBQUI_AUTH_MODE: "authly"
      JOOBQUI_AUTH_ISSUER: "https://portal.joobqui.com"
      JOOBQUI_AUTH_KEY_ID: "k2026"
      JOOBQUI_STRIPE_STARTER_PRICE: "price_starter_id"
      JOOBQUI_STRIPE_TEAM_PRICE: "price_team_id"
      JOOBQUI_STRIPE_ENTERPRISE_PRICE: "price_enterprise_id"
      JOOBQUI_STRIPE_LIVE_MODE: "true"
      DATABASE_URL_FILE: "/run/secrets/database_url"
      JOOBQUI_ENCRYPTION_KEYS_FILE: "/run/secrets/encryption_keys"
      JOOBQUI_SECRETS_KEY_FILE: "/run/secrets/secrets_key"
      JOOBQUI_AUTH_SIGNING_KEY_FILE: "/run/secrets/auth_signing_key"
      JOOBQUI_AUTH_PUBLIC_KEYS_FILE: "/run/secrets/auth_public_keys"
      JOOBQUI_STRIPE_SECRET_KEY_FILE: "/run/secrets/stripe_secret_key"
      JOOBQUI_STRIPE_WEBHOOK_SECRET_FILE: "/run/secrets/stripe_webhook_secret"
    secrets:
      - database_url
      - encryption_keys
      - secrets_key
      - auth_signing_key
      - auth_public_keys
      - stripe_secret_key
      - stripe_webhook_secret
```

### Option B: Fly.io

1. Create a Fly app and attach a managed Postgres cluster:
   ```bash
   fly apps create joobqui-control-plane
   fly postgres create --name joobqui-control-db
   fly postgres attach joobqui-control-db --app joobqui-control-plane
   ```
2. Stage secrets:
   ```bash
   fly secrets set --app joobqui-control-plane \
     JOOBQUI_PUBLIC_ORIGIN="https://portal.joobqui.com" \
     JOOBQUI_AUTH_MODE="authly" \
     JOOBQUI_AUTH_ISSUER="https://portal.joobqui.com" \
     JOOBQUI_AUTH_KEY_ID="k2026" \
     JOOBQUI_ENCRYPTION_KEYS="$(cat secrets/encryption_keys)" \
     JOOBQUI_SECRETS_KEY="$(cat secrets/secrets_key)" \
     JOOBQUI_AUTH_SIGNING_KEY="$(cat secrets/auth_signing.pem)" \
     JOOBQUI_AUTH_PUBLIC_KEYS="$(cat secrets/auth_public_keys.json)" \
     JOOBQUI_STRIPE_SECRET_KEY="sk_live_..." \
     JOOBQUI_STRIPE_WEBHOOK_SECRET="whsec_..." \
     JOOBQUI_STRIPE_STARTER_PRICE="price_..." \
     JOOBQUI_STRIPE_TEAM_PRICE="price_..." \
     JOOBQUI_STRIPE_ENTERPRISE_PRICE="price_..."
   ```
3. Deploy using `Dockerfile`:
   ```bash
   fly deploy --app joobqui-control-plane --dockerfile Dockerfile --build-secret github_token="$GITHUB_TOKEN"
   ```

---

## 7. Stripe Webhook Setup

Configure a Stripe webhook endpoint pointing to:

```text
https://portal.joobqui.com/billing/stripe/webhook
```

Pin the endpoint to API version `2024-06-20` (`StripeHTTP::API_VERSION`) and subscribe to these 7 events
(`checkout.session.completed` is not read: the subscription events carry the evidence):
- `customer.subscription.created`
- `customer.subscription.updated`
- `customer.subscription.deleted`
- `invoice.paid`
- `invoice.payment_failed`
- `charge.dispute.created`
- `charge.refunded`

---

## 8. Day-2 Platform Creator CLI Operations

All commands run via `joobqui-control-plane <command>`:

| Command | Purpose |
| :--- | :--- |
| `joobqui-control-plane migrate` | Apply pending Control Plane PostgreSQL migrations |
| `joobqui-control-plane doctor` | Check config, PostgreSQL connectivity, schema version, identity (Authly) and Stripe setup (mode and tiers sold) |
| `joobqui-control-plane healthcheck` | Probe `GET http://127.0.0.1:$PORT/health/live` (used by container `HEALTHCHECK`) |
| `joobqui-control-plane bootstrap SLUG NAME EMAIL USERNAME` | Provision the Platform Creator organization and `platform_admin` account (reads `JOOBQUI_BOOTSTRAP_PASSWORD`) |
| `joobqui-control-plane platform:grant-license ORG_UUID TIER [DAYS]` | Grant or override a customer organization's license (`starter`, `team`, or `enterprise`, default `365` days) with `manual_override = true` |
| `joobqui-control-plane platform:clear-override ORG_UUID` | End a manual grant: Stripe evidence decides again (no subscription means no licence) |
| `joobqui-control-plane billing:attach-customer ORG_UUID cus_...` | Attach an existing Stripe customer (for example one invoiced by hand) to an organization, replacing the manual placeholder |
| `joobqui-control-plane member-add ORG_UUID EMAIL USERNAME admin` | Add an administrator to an organization (reads `JOOBQUI_BOOTSTRAP_PASSWORD`) |
| `joobqui-control-plane account-password ACCOUNT_ID` | Reset an account's password and revoke its active sessions/tokens (reads `JOOBQUI_RESET_PASSWORD`) |
| `joobqui-control-plane account-mfa-reset ACCOUNT_ID` | Remove an account's 2FA factor and revoke its active sessions/tokens |
| `joobqui-control-plane sessions-revoke-all` | Emergency global revocation of all browser sessions and OAuth tokens |
