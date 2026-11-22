# Deploying the JoobQUI Control Plane (License & Deployment Portal)

> **Audience:** Platform Creator / Operator (`joobqui-control-plane` / `Dockerfile`).
> This guide is private to the Control Plane operator. Self-hosted customers deploy `joobqui-selfhosted` (`Dockerfile.selfhosted`).

---

## 1. Architecture Overview

The **Control Plane** (`bin/joobqui-control-plane`, built from `src/control.cr` and `Dockerfile`) is a stateless Crystal + Azu web service backed by **PostgreSQL** (no Redis required). It provides:
- **Customer Self-Service License Portal (`/ui/`)**: Organization sign-up (`POST /auth/signup`, closed with `403 sign_up_closed` unless `JOOBQUI_SIGNUP_POLICY=open`; the body must carry `accept_terms: true` or the answer is `422 terms_not_accepted` and nothing is made: the acceptance is stored with the Terms version, see OPERATIONS.md "Terms acceptance"), Stripe checkout & billing portal (`Pro` monthly or yearly, `Enterprise` yearly), and connecting self-hosted servers: by device code (`/ui/connect`: an organization admin approves the short code the server shows; the server polls and collects its Smart License Key `jq_lic_<jwt>.<secret>`, and only then is the deployment registered or an active one at that origin reconnected) or by enrollment token (unattended installs). Customers never copy a key.
- **Deployment Heartbeat & Auto-Renewal (`POST /v1/licensing/heartbeat`)**: Authenticates customer self-hosted deployments via Basic Auth (`deployment_id:secret`), records seat/version telemetry, and returns renewed RS256-signed Smart License Keys.
- **Connecting self-hosted servers**: `POST /v1/licensing/device/authorize` `{origin, name, software_version, public_key}` (public; global ceiling, and 10/min and 20 pending per address when the client address header names the caller; answers `device_code`, `user_code`, `verification_uri(_complete)`, `expires_in` 600, `interval` 5), `POST /v1/licensing/device/lookup` `{user_code}` and `POST /v1/licensing/device/approve|deny` `{user_code}` (org admin in person, audited critical, throttled per account and address), `POST /v1/licensing/device/token` `{device_code}` (public; RFC 8628 answers, the licence once), `GET|POST /v1/licensing/enrollment-tokens`, `POST /v1/licensing/enrollment-tokens/:id/revoke` (org admin in person, audited critical; tokens are hash-only, 1-168 h, 1-10 uses, optional allowed origin), `POST /v1/licensing/enroll` `{token, origin, name, software_version, public_key}` (public, 10/min per address), and `POST /v1/licensing/self/disable` (Basic `deployment_id:secret`, plus the installation key's signature once registered; `joobqui-selfhosted disconnect --yes`). Only heartbeat and self-disable are signed; the secret alone still authenticates `/oauth/token` and `/oauth/introspect`. Tables: `licensed_device_requests`, `licensed_enrollment_tokens`, `licensed_checkin_nonces`. `POST /v1/licensing/deployments` and `/rotate` remain in the API but the portal UI no longer calls them.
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
| `JOOBQUI_STRIPE_PRO_MONTHLY_PRICE` | Stripe Price ID of **Pro, monthly** (unlimited active users, 1 deployment, no SSO) |
| `JOOBQUI_STRIPE_PRO_YEARLY_PRICE` | Stripe Price ID of **Pro, yearly** |
| `JOOBQUI_STRIPE_ENTERPRISE_YEARLY_PRICE` | Stripe Price ID of **Enterprise, yearly** (unlimited users, 100 deployments, OIDC SSO). Unset: Enterprise is contact-sales and Checkout answers `422 tier_not_self_serve` for it |
| `JOOBQUI_STRIPE_PRO_EXTRA_DEPLOYMENT_MONTHLY_PRICE`, `JOOBQUI_STRIPE_PRO_EXTRA_DEPLOYMENT_YEARLY_PRICE` | Optional. The price of an extra Pro deployment, so a subscription that carries it stays licensed. Never sold in Checkout: an operator adds it to the subscription and runs `platform:extra-deployments` (below). Each needs the Pro price of the same interval |
| `JOOBQUI_STRIPE_LIVE_MODE` | `true` (default) or `false` (with `sk_test_`/`rk_test_` keys) |
| `JOOBQUI_STRIPE_HOSTED_DOMAIN` | Optional. The Stripe custom domain (Settings > Business > Custom domains), for example `pay.joobq.io`. With one, Checkout and portal addresses use it, the licensing status (`GET /v1/licensing`) carries it as `billing_domain` so the console follows it too, and without this variable the Portal refuses them (`503 billing_redirect_invalid`) |
| `JOOBQUI_STRIPE_TERMS_CONSENT` | `false` (default) or `true`: Checkout asks for the Terms of Service checkbox. Set the Terms and Privacy URLs in the Stripe Dashboard (Settings > Public details) first: Stripe refuses to create a session without them. The sign-up acceptance and the Terms version in every session's metadata do not depend on it |
| `JOOBQUI_BILLING_GRACE_DAYS` | `7` (0 to 30): a renewal that failed keeps the licence active this many days from the unpaid period's start |

`serve` and `doctor` refuse to start when Stripe is configured without Authly, when the key's mode disagrees with `JOOBQUI_STRIPE_LIVE_MODE`, when `JOOBQUI_AUTH_ISSUER` is not `JOOBQUI_PUBLIC_ORIGIN` (normalized), when no Pro or Enterprise price is set (an extra-deployment price alone is not enough), when two plans share a price id, or when an extra-deployment price has no Pro price of its interval. The Starter, Team, Enterprise and old self-hosted price variables are no longer read. A plan without a price is never sold at another plan's price.

### Optional Runtime Variables

| Variable | Default | Description |
| :--- | :--- | :--- |
| `PORT` | `4000` | HTTP listener port |
| `HOST` | `0.0.0.0` | HTTP bind address |
| `JOOBQUI_DB_POOL_SIZE` | `20` | PostgreSQL connection pool size (`2..100`) |
| `JOOBQUI_SELF_HOSTED_MAX_DEPLOYMENTS` | `1` | Default fallback deployment limit |
| `JOOBQUI_MFA_REQUIRED_ROLES` | *(empty)* | Comma-separated roles requiring TOTP 2FA (e.g. `admin`) |
| `JOOBQUI_SIGNUP_POLICY` | `closed` | `open` lets customers sign up at `POST /auth/signup` (needs Authly and SMTP): the account stays unverified, with no licence, until the mailed link is followed; the answer is `202 {"verification":"sent"}` and no session |
| `JOOBQUI_CHECKOUT_MODE` | `open` | `closed` sells nothing yet: `POST /v1/licensing/checkout` answers `409 checkout_not_open` and `GET /v1/licensing` lists no plan (`checkout_open: false`), whether or not Stripe is configured. Sign-up, the 14-day trial, existing subscriptions, webhooks and the billing portal are unaffected. Use it before launch with `JOOBQUI_SIGNUP_POLICY=open` |
| `JOOBQUI_MAIL_POSTAL_ADDRESS` | *(unset)* | The postal address every Portal mail names in its footer (account mails, licence and trial notices; commercial mail must carry one). One line, at most 200 characters; unset: no address line. Use the address the website prints |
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
# The password comes from a file, never from the command line: a value typed there stays in the shell history and
# shows in the process list. 12 to 72 bytes; delete the file afterwards.
umask 077 && printf '%s' 'choose-a-long-password' > creator-password.txt
docker run --rm \
  --env-file .env.control-plane \
  -v "$PWD/creator-password.txt:/run/secrets/creator_password:ro" \
  -e JOOBQUI_BOOTSTRAP_PASSWORD_FILE=/run/secrets/creator_password \
  joobqui-control-plane:latest \
  bootstrap platform "JoobQUI Platform" creator@yourdomain.com creator
rm creator-password.txt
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
      JOOBQUI_STRIPE_PRO_MONTHLY_PRICE: "price_pro_monthly_id"
      JOOBQUI_STRIPE_PRO_YEARLY_PRICE: "price_pro_yearly_id"
      JOOBQUI_STRIPE_ENTERPRISE_YEARLY_PRICE: "price_enterprise_yearly_id"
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

### Rate limits in front of the public connect routes

The routes self-hosted servers call before they have any credentials are public: `POST /v1/licensing/device/authorize`
and `POST /v1/licensing/device/token` (Sign in with JoobQ) and `POST /v1/licensing/enroll` (enrollment tokens). The
portal limits them itself (OPERATIONS.md, "Connecting servers, copy signals and limits"): per caller only when
`JOOBQUI_CLIENT_IP_HEADER` names the caller, otherwise only with global buckets, which a flood can spend. Set
`JOOBQUI_CLIENT_IP_HEADER` to the header your proxy sets, and also limit these routes per address at the proxy, so a
flood is refused before it reaches the portal. A server polls `device/token` at the interval the portal gives it
(and slower after `slow_down`) for at most 10 minutes, so per-address limits of the order below leave room for many
servers behind one NAT. With nginx:

```nginx
limit_req_zone $binary_remote_addr zone=joobq_connect:10m rate=30r/m;
limit_req_zone $binary_remote_addr zone=joobq_enroll:10m rate=10r/m;

server {
  # ... TLS, proxy_pass to the portal for everything else ...
  location ~ ^/v1/licensing/device/(authorize|token)$ {
    limit_req zone=joobq_connect burst=30 nodelay;
    limit_req_status 429;
    proxy_set_header X-Real-IP $remote_addr;
    proxy_pass http://control-plane:4000;
  }
  location = /v1/licensing/enroll {
    limit_req zone=joobq_enroll burst=10 nodelay;
    limit_req_status 429;
    proxy_set_header X-Real-IP $remote_addr;
    proxy_pass http://control-plane:4000;
  }
}
```

Caddy has no rate limiter of its own; with the `caddy-ratelimit` plugin (github.com/mholt/caddy-ratelimit) built in:

```caddyfile
app.joobq.io {
  rate_limit {
    zone connect {
      match {
        path /v1/licensing/device/authorize /v1/licensing/device/token
      }
      key {remote_host}
      events 60
      window 2m
    }
    zone enroll {
      match {
        path /v1/licensing/enroll
      }
      key {remote_host}
      events 10
      window 1m
    }
  }
  reverse_proxy control-plane:4000 {
    header_up X-Real-IP {remote_host}
  }
}
```

A self-hosted server that gets a `429` while it polls `device/token` keeps polling, slower (the portal's own
`rate_limited` counts as `slow_down`; a proxy's answer, which has no JSON body, as "portal unavailable", which doubles the
interval up to its maximum), so these limits do not fail a connect that is being approved. A `429` on `authorize` or
`enroll` is shown to the admin as "The JoobQ portal could not be reached"; they try again.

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
     JOOBQUI_STRIPE_PRO_MONTHLY_PRICE="price_..." \
     JOOBQUI_STRIPE_PRO_YEARLY_PRICE="price_..." \
     JOOBQUI_STRIPE_ENTERPRISE_YEARLY_PRICE="price_..."
   ```
3. Deploy using `Dockerfile`. The `fly.toml` at the repository root belongs to the self-hosted server (another app,
   `Dockerfile.selfhosted`, its own environment and processes), and `fly deploy` reads it by default: give the control
   plane a configuration of its own and name it, or the deploy builds and configures the wrong product.
   ```bash
   cat > fly.control-plane.toml <<'TOML'
   app = 'joobqui-control-plane'
   primary_region = 'ewr'
   kill_signal = 'SIGTERM'

   [build]
     dockerfile = 'Dockerfile'

   [deploy]
     release_command = 'migrate' # the image's entry point is joobqui-control-plane

   [env]
     PORT = '8080'
     JOOBQUI_CLIENT_IP_HEADER = 'Fly-Client-IP'

   [http_service]
     internal_port = 8080
     force_https = true

     [[http_service.checks]]
       method = 'GET'
       path = '/health/ready'
       interval = '15s'
       timeout = '5s'
   TOML
   fly deploy --config fly.control-plane.toml --build-secret github_token="$GITHUB_TOKEN"
   ```
   This file is an example, not a deployment that is run: the hosted portal is on Render (`render.yaml`).

---

## 7. Stripe Webhook Setup

Configure a Stripe webhook endpoint pointing to:

```text
https://portal.joobqui.com/billing/stripe/webhook
```

Pin the endpoint to API version `2024-06-20` (`StripeHTTP::API_VERSION`) and subscribe to these 7 events
(the subscription events carry the evidence). Add `checkout.session.completed` as an eighth: it is read only to record the Terms acceptance Checkout reports (`JOOBQUI_STRIPE_TERMS_CONSENT`); without it that acceptance is not recorded and nothing else changes:
- `customer.subscription.created`
- `customer.subscription.updated`
- `customer.subscription.deleted`
- `invoice.paid`
- `invoice.payment_failed`
- `charge.dispute.created`
- `charge.refunded`
- `checkout.session.completed` (the Terms acceptance only)

---

## 8. Day-2 Platform Creator CLI Operations

All commands run via `joobqui-control-plane <command>`:

| Command | Purpose |
| :--- | :--- |
| `joobqui-control-plane migrate` | Apply pending Control Plane PostgreSQL migrations |
| `joobqui-control-plane doctor` | Check config, PostgreSQL connectivity, schema version, identity (Authly) and Stripe setup (mode and tiers sold) |
| `joobqui-control-plane healthcheck` | Probe `GET http://127.0.0.1:$PORT/health/live` (used by container `HEALTHCHECK`) |
| `joobqui-control-plane bootstrap SLUG NAME EMAIL USERNAME` | Provision the Platform Creator organization and `platform_admin` account (reads `JOOBQUI_BOOTSTRAP_PASSWORD`) |
| `joobqui-control-plane platform:grant-license ORG_UUID TIER [DAYS]` | Grant or override a customer organization's license (`pro` or `enterprise`; default `365` days) with `manual_override = true` |
| `joobqui-control-plane platform:extra-deployments ORG_UUID N` | Set the deployments an organization has beyond its tier's (0 to 100, Pro only; not on a manual licence); audited as `platform.extra_deployments`. Add the matching add-on item to its Stripe subscription first (see `OPERATIONS.md`, "Stripe") |
| `joobqui-control-plane platform:clear-override ORG_UUID` | End a manual grant: Stripe evidence decides again (no subscription means no licence) |
| `joobqui-control-plane billing:attach-customer ORG_UUID cus_...` | Attach an existing Stripe customer (for example one invoiced by hand) to an organization, replacing the manual placeholder |
| `joobqui-control-plane member-add ORG_UUID EMAIL USERNAME admin` | Add an administrator to an organization (reads `JOOBQUI_BOOTSTRAP_PASSWORD`) |
| `joobqui-control-plane account-password ACCOUNT_ID` | Reset an account's password and revoke its active sessions/tokens (reads `JOOBQUI_RESET_PASSWORD`) |
| `joobqui-control-plane account-mfa-reset ACCOUNT_ID` | Remove an account's 2FA factor and revoke its active sessions/tokens |
| `joobqui-control-plane sessions-revoke-all` | Emergency global revocation of all browser sessions and OAuth tokens |
