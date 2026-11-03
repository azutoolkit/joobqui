---
description: >-
  Purchase a self-hosted subscription in the JoobQUI SaaS Console, register your
  HTTPS origin, and deploy joobqui-selfhosted with Docker Compose.
icon: server
layout:
  title:
    visible: true
  description:
    visible: true
  tableOfContents:
    visible: true
  outline:
    visible: true
  pagination:
    visible: true
---

# Deploy & Activate Paid Self-Hosted JoobQUI

Want to run the full JoobQUI console and operational backend (`joobqui-selfhosted`) inside your own VPC or cluster while managing organization memberships and billing centrally through JoobQUI SaaS?

This guide walks you through purchasing a self-hosted license, registering your deployment origin, and launching `joobqui-selfhosted` with Docker Compose.

```mermaid
sequenceDiagram
    autonumber
    actor Admin as Org Admin
    participant SaaS as JoobQUI SaaS Console
    participant Stripe as Stripe Checkout
    participant SelfHost as joobqui-selfhosted (Your VPC)

    Admin->>SaaS: Open "Self-hosted licenses" -> Purchase license
    SaaS->>Stripe: Redirect to Stripe-hosted Checkout
    Stripe-->>SaaS: Webhook confirms paid recurring subscription
    Admin->>SaaS: Register origin (https://queues.internal.example.com)
    SaaS-->>Admin: Issue one-time Deployment Client ID & Secret
    Admin->>SelfHost: Configure env & secret files, start container
    Admin->>SelfHost: Visit https://queues.internal.example.com/ui/
    SelfHost->>SaaS: First-party OAuth + S256 PKCE sign-in & license check
    SaaS-->>SelfHost: Issue opaque token (verified every 5s)
```

---

## Prerequisites

- An active organization administrator account on the JoobQUI SaaS Console.
- Docker Engine with Docker Compose v2 on your target host.
- A PostgreSQL database (for self-hosted operational records, audit trail, and notification channels) and your existing JoobQ Redis instance.
- An HTTPS domain name for your self-hosted console (e.g., `https://queues.example.com`).

---

## Step-by-Step Deployment

{% stepper %}
{% step %}
### Purchase a License & Register Your Deployment Origin

1. Sign in to the **JoobQUI SaaS Console** as an organization **`admin`**.
2. Navigate to **Self-hosted licenses** and click **Purchase license**.
3. Complete the Stripe-hosted checkout. Once payment is confirmed, refresh the license page.
4. Under **Register deployment**, enter your exact HTTPS origin (with no path or trailing slash):
   ```text
   https://queues.example.com
   ```
   *(The OAuth callback path is automatically fixed to `https://queues.example.com/api/v1/saas/callback`.)*
5. **Save the returned Client ID (`JOOBQUI_SAAS_CLIENT_ID`) and Client Secret immediately!**

{% hint style="warning" %}
SaaS stores only the hash of the client secret; the plaintext secret is shown once. If you lose the secret, simply revoke the deployment in SaaS and register the origin again.
{% endhint %}
{% endstep %}

{% step %}
### Prepare Your Environment and Secret Files

Create your `.env` configuration for `deploy/selfhosted.compose.yml`:

{% code title=".env" lineNumbers="true" %}
```dotenv
JOOBQUI_SELF_HOSTED_IMAGE=ghcr.io/azutoolkit/joobqui-selfhosted:latest
JOOBQUI_SELF_HOSTED_PUBLIC_ORIGIN=https://queues.example.com
JOOBQUI_SELF_HOSTED_DOMAIN=queues.example.com
JOOBQUI_SAAS_ISSUER=https://console.example.com
JOOBQUI_SAAS_ORGANIZATION_ID=0192e5a0-your-org-uuid
JOOBQUI_SAAS_CLIENT_ID=0192e5b2-your-deployment-uuid
```
{% endcode %}

Next, populate the private `secrets/` directory (mode `0700`, files readable by container UID `10001`):

{% code title="Create Secret Files" lineNumbers="true" %}
```sh
mkdir -p secrets && chmod 700 secrets

# 1. Your deployment secret from Step 1
printf "%s" "your-one-time-saas-client-secret" > secrets/saas_client_secret

# 2. Random 32-byte session secret
openssl rand -hex 32 > secrets/selfhosted_session_secret

# 3. PostgreSQL credentials for the self-hosted console database
openssl rand -hex 24 > secrets/selfhosted_postgres_password
printf "postgres://joobqui:%s@postgres:5432/joobqui" "$(cat secrets/selfhosted_postgres_password)" > secrets/selfhosted_database_url

# 4. Connection URL to your existing JoobQ Redis
printf "rediss://default:your-redis-pass@redis.internal:6379/0" > secrets/selfhosted_redis_url

chmod 444 secrets/*
```
{% endcode %}
{% endstep %}

{% step %}
### Run Migrations and Start the Server

Run the database migrations and start the HTTPS stack:

{% code title="Start Self-Hosted Stack" %}
```sh
docker compose -f deploy/selfhosted.compose.yml run --rm migrate
docker compose -f deploy/selfhosted.compose.yml --profile https up -d
```
{% endcode %}

Verify the running binary and version:

{% code title="Verify Version" %}
```sh
docker compose -f deploy/selfhosted.compose.yml run --rm app ./joobqui version
```
{% endcode %}
{% endstep %}

{% step %}
### Sign In and Operate

Open **`https://queues.example.com/ui/`** in your browser:
1. You will be redirected to the JoobQUI SaaS Console to sign in and consent to the deployment using S256 PKCE.
2. Once authorized, you land back on your self-hosted console with your organization role (`viewer`, `operator`, or `admin`) enforced automatically!

{% hint style="info" %}
**What happens if a subscription expires or a member is removed?**
`LicensedGate` caches positive identity and license checks for **5 seconds** (and checks active WebSocket streams every 5 seconds). Revoking a member in SaaS or canceling a subscription closes console access within seconds—while **never** deleting your jobs or stopping your external background workers.
{% endhint %}
{% endstep %}
{% endstepper %}
