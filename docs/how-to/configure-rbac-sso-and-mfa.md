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

*How-to · JoobQUI*

Give people the right role, issue API tokens for scripts, require two-factor authentication, and connect single sign-on.


Roles and what each may do are listed in [Console pages and role permissions](../reference/console-and-rbac-matrix.md).

## 1. Manage Accounts & Members

{% tabs %}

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

## 2. Issue API Tokens for Scripts and Prometheus

Never use a browser session cookie in automation scripts or monitoring scrapers. JoobQUI supports two kinds of bearer tokens:

{% tabs %}
{% tab title="🔑 Option A: Console-Managed Tokens (Recommended)" %}
1. Sign in as an **`admin`** in the browser console.
2. Open **Access** (`/ui/access`).
3. Create a token with a descriptive name (e.g., `prometheus-scraper` or `ci-deploy-bot`), select its role (`viewer`, `operator` or `admin`), and optionally set **Expires in (days)**; left empty, it never expires.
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

## 3. Enable and Require TOTP Two-Factor Authentication (2FA)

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
./bin/joobqui-selfhosted accounts:mfa:reset user@example.com
```

Resetting 2FA automatically ends all active sessions and revokes every API token that account created.

</details>

---

## 4. Connect OpenID Connect (OIDC) Single Sign-On

{% hint style="info" %}
Single sign-on is part of the Team and Enterprise licence tiers. On a Starter licence the sign-on routes answer `402 sso_upgrade_required`.
{% endhint %}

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


To keep a user's role fixed whatever their identity provider's groups say, set it on the **Access** page (`PUT /users/:id`): that locks the role, and later sign-ins no longer change it from the `groups` claim.
