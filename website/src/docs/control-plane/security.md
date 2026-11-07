---
description: Turn on two-factor authentication for your portal account, and create automation clients for scripts that call the portal.
---

# Secure your portal account

*Control plane · JoobQUI*

All of this is on the portal's **Security** page.

## Two-factor authentication

1. Click **Set up authenticator**: the portal shows a setup key. Enter it in your authenticator app (TOTP).
2. Enter the app's six-digit code to turn it on. The portal then shows **10 recovery codes** once: store them. Each works once,
   in place of a code, if you lose the app.
3. From then on, sign-in asks for a code after the password.

You can make new recovery codes (the old ones stop working) and turn two-factor off, with your password and a current
code; turning it off signs you out. When the portal requires two-factor authentication for your role, it cannot be turned off
(`403 mfa_required_for_role`).

## Automation clients

For a script or service that calls the portal's API (`/v1/...`, described by `GET /v1/openapi.json`), an admin creates
an **automation client** (an OAuth 2 machine client): a name, and **Read** (`console:read`) or **Read and operate**
(`console:read console:write`). The portal answers once with the `client_id`, the `client_secret` and the token URL
(`https://app.joobq.io/oauth/token`), where the service gets five-minute access tokens with the client-credentials grant.
Save the secret then: it is only shown once. **Rotate secret** replaces the secret; **Revoke** ends the client. A client acts for
the admin who made it, with that person's current role, and they must stay an active member of the organization.

{% hint style="warning" %}
These keys open your organization's licences and deployments. Keep them in a secret manager, never in a repository, and
revoke what you no longer use. The keys of your self-hosted server (its licence key, the SDK token, its API tokens) are
separate: see [Configure the server](/docs/self-hosted/configure).
{% endhint %}
