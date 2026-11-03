---
description: >-
  Configure role-based access control (viewer, operator, admin), issue scoped
  API tokens, enforce TOTP 2FA, and connect OpenID Connect (OIDC) SSO.
icon: user-shield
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

# Configure RBAC, API Tokens, 2FA & OIDC SSO

JoobQUI is built for real engineering teams where some teammates only need visibility (`viewer`), on-call engineers need operational controls (`operator`), and platform leads manage access and security (`admin`).

This guide walks through configuring role-based access control, issuing API tokens for scripts, requiring TOTP two-factor authentication, and connecting an OpenID Connect (OIDC) identity provider.

---

## 1. Understand the Three Roles

Every route in JoobQUI enforces a strict role hierarchy (`viewer` < `operator` < `admin`):

| Role | What They Can Do |
| :--- | :--- |
| **`viewer`** | Read queues, jobs (with secret keys masked), dead letters, workers, workflows, schedules, alerts, exports, and Prometheus `/metrics`; manage their own 2FA. |
| **`operator`** | Everything a `viewer` can do, **plus**: pause/resume/clear/resize queues; retry/delete jobs; redrive/purge dead letters; start, signal, update, cancel, terminate, and bulk-manage workflows; pause/resume/trigger schedules; create/delete alert rules and acknowledge alerts. |
| **`admin`** | Everything an `operator` can do, **plus**: manage users and roles, issue and revoke API tokens, promote/retire/re-pin worker builds, configure notification channels, and read/export the audit log. |

---

## 2. Manage Accounts & Members

{% tabs %}
{% tab title="☁️ SaaS Control Plane CLI" %}
In the SaaS Console, organization administrators manage members from the **Access** page (`/ui/access`), or deployment operators can provision accounts via `bin/joobqui`:

{% code title="SaaS Account & Member Provisioning" %}
```sh
# Bootstrap the first organization and admin account
JOOBQUI_BOOTSTRAP_PASSWORD_FILE=/run/secrets/bootstrap_pw \
  ./bin/joobqui bootstrap acme "Acme Corp" ada@example.com ada

# Add or update a member's role (viewer, operator, or admin)
JOOBQUI_BOOTSTRAP_PASSWORD_FILE=/run/secrets/member_pw \
  ./bin/joobqui member-add ORGANIZATION_UUID grace@example.com grace operator
```
{% endcode %}
{% endtab %}

{% tab title="🏠 Self-Hosted Standalone CLI" %}
On standalone self-hosted deployments (`bin/joobqui-selfhosted`), manage accounts and one-use invite codes with:

{% code title="Self-Hosted Account CLI" %}
```sh
./bin/joobqui-selfhosted accounts:create ada@example.com ada --role admin
./bin/joobqui-selfhosted accounts:role grace@example.com operator
./bin/joobqui-selfhosted invites:create 7 --role viewer
```
{% endcode %}
{% endtab %}
{% endtabs %}

---

## 3. Issue API Tokens for Scripts and Prometheus

Never use a browser session cookie in automation scripts or monitoring scrapers. JoobQUI supports two kinds of bearer tokens:

{% tabs %}
{% tab title="🔑 Option A: Console-Managed Tokens (Recommended)" %}
1. Sign in as an **`admin`** in the browser console.
2. Open **Access** (`/ui/access`) or **Security** (`/ui/security`).
3. Create a token with a descriptive name (e.g., `prometheus-scraper` or `ci-deploy-bot`), select its role (`viewer` or `operator`), and set an expiration date.
4. Copy the plaintext token immediately—JoobQUI only stores its **SHA-256 hash** in PostgreSQL and never displays the secret again.

{% code title="Using a Bearer Token" %}
```sh
curl -H "Authorization: Bearer $JOOBQUI_TOKEN" \
  https://queues.example.com/api/v1/queues
```
{% endcode %}

{% hint style="warning" %}
**Session-Only Admin Protection**: Even an `admin` API token stored in PostgreSQL is refused (`403 session_required`) if it tries to create/revoke tokens, modify/erase users, or edit notification channels. Account and channel governance always requires an interactive browser session.
{% endhint %}
{% endtab %}

{% tab title="⚙️ Option B: Environment Variable Tokens (JOOBQUI_API_TOKENS)" %}
For stateless container deployments, pass comma-separated SHA-256 hashes (with an optional `:viewer`, `:operator`, or `:admin` suffix) in `JOOBQUI_API_TOKENS`:

{% code title="Generate SHA-256 Token Hash" %}
```sh
# Generate a token and its SHA-256 hash
TOKEN="jq_$(openssl rand -hex 24)"
HASH=$(printf "%s" "$TOKEN" | shasum -a 256 | cut -d" " -f1)

# Give $HASH:viewer to the server, and $TOKEN to Prometheus
export JOOBQUI_API_TOKENS="${HASH}:viewer"
```
{% endcode %}
{% endtab %}
{% endtabs %}

---

## 4. Enable and Require TOTP Two-Factor Authentication (2FA)

1. **Set a dedicated secrets key**: In production, set `JOOBQUI_SECRETS_KEY` (32+ random characters) before anyone enrolls in 2FA:
   {% code title="Environment Variable" %}
   ```sh
   export JOOBQUI_SECRETS_KEY="$(openssl rand -hex 32)"
   ```
   {% endcode %}
2. **Enroll from the Console**: Any signed-in user can open **Security** (`/ui/security`), scan the browser-rendered QR code with their authenticator app (1Password, Google Authenticator, Authy), enter a 6-digit code, and save their **10 one-time recovery codes**.
3. **Require 2FA for Privileged Roles**: Force `admin` and `operator` accounts to enroll at their next sign-in:
   {% code title="Environment Variable" %}
   ```sh
   export JOOBQUI_MFA_REQUIRED_ROLES="admin,operator"
   ```
   {% endcode %}

<details>
<summary><strong>How to recover a teammate's lost phone or recovery codes</strong></summary>

An admin can click **Reset 2FA** on the **Access** page, or run the CLI task:

```sh
# SaaS Control Plane
./bin/joobqui account-mfa-reset ACCOUNT_ID

# Self-Hosted
./bin/joobqui-selfhosted accounts:mfa:reset user@example.com
```

Resetting 2FA automatically ends all active sessions and revokes every API token that account created.

</details>

---

## 5. Connect OpenID Connect (OIDC) Single Sign-On

JoobQUI supports standard OIDC Authorization Code flow with PKCE (`RS256` or `ES256` ID tokens with `email_verified: true`).

### 1. Register Redirect URI at Your Provider (Okta, Google, Auth0, Entra ID)
Register the callback URL:
```text
https://queues.example.com/api/v1/auth/oidc/callback
```

### 2. Configure OIDC Environment Variables

{% code title=".env (OIDC Configuration)" lineNumbers="true" %}
```sh
export JOOBQUI_PUBLIC_URL="https://queues.example.com"
export JOOBQUI_OIDC_ISSUER="https://idp.example.com"
export JOOBQUI_OIDC_CLIENT_ID="joobqui-console"
export JOOBQUI_OIDC_CLIENT_SECRET="your-oidc-client-secret"
export JOOBQUI_OIDC_NAME="Acme SSO"

# Map IdP groups claim ("groups" by default) to JoobQUI roles.
# Highest matching role wins; "*" is the fallback for authenticated users in no listed group.
export JOOBQUI_OIDC_ROLE_MAP="platform-admins=admin,sre-oncall=operator,*=viewer"

# Optional: restrict allowed email domains
export JOOBQUI_OIDC_ALLOWED_DOMAINS="example.com,acme.io"

# Optional: require SSO for everyone except admins (admins keep password login for IdP outages)
export JOOBQUI_OIDC_ONLY="true"
```
{% endcode %}

```mermaid
sequenceDiagram
    autonumber
    actor User as Engineer
    participant Console as JoobQUI (/api/v1/auth/oidc/*)
    participant IdP as OIDC Provider (Okta / Auth0)

    User->>Console: Click "Sign in with Acme SSO"
    Console-->>User: 302 Redirect to IdP (with PKCE code_challenge & state)
    User->>IdP: Authenticate & Consent
    IdP-->>Console: GET /api/v1/auth/oidc/callback?code=...&state=...
    Console->>IdP: Exchange code + PKCE code_verifier for ID Token
    IdP-->>Console: Signed ID Token (RS256/ES256, email_verified: true, groups: ["sre-oncall"])
    Console->>Console: Map group "sre-oncall" -> role "operator"<br/>(unless admin manually locked role)
    Console-->>User: Set encrypted session cookie & redirect to /ui/
```

{% hint style="info" %}
**Locking a Role**: Normally, JoobQUI updates a user's role from their OIDC `groups` claim at each sign-in. If an admin manually assigns a user's role in the console (`PUT /users/:id`), JoobQUI sets `role_locked = true` on that account so OIDC group changes will not overwrite the admin's decision.
{% endhint %}
