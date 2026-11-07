---
description: Buy a self-hosted licence, register each deployment's HTTPS origin, copy its licence key, and rotate or disable it later.
---

# Buy a licence and register deployments

*Control plane · JoobQUI*

Everything here is on the portal's **Deployments & licensing** page (the **Self-Hosted License & Deployments** panel).
Every organization member can read it; buying, registering, rotating and disabling need an organization admin.

## Buy a licence

| Tier | Seats (active accounts on a deployment) | Deployments | Single sign-on |
| --- | --- | --- | --- |
| Starter | 5 | 1 | no |
| Team | 25 | 3 | yes |
| Enterprise | unlimited | 10 | yes |

Choose a tier and click **Purchase _tier_ license**. Starter and Team are paid monthly through a Stripe-hosted checkout
(taxes are added there where they apply); Enterprise is sold by contact (**Contact sales**). The panel shows **Paid
license active** once Stripe has confirmed the payment. **Upgrade or change plan** opens Stripe's billing portal, where
you switch plans or cancel; a cancelled licence runs to the end of the paid period.

If a renewal fails, the licence stays active for 7 days from the start of the unpaid period, then stops. A refund or a
dispute ends it at once.

## Register a deployment

1. Under the deployments, enter a **Deployment label** and the **Deployment HTTPS origin** exactly as people and workers
   reach the server, for example `https://queues.example.com`. The origin must be `https` with a host and an optional
   port: no path, query or credentials (`422 https_origin_required` otherwise).
2. Click **Register deployment & mint Smart License Key**. Registering needs an active paid licence
   (`402 paid_license_required`) and a free deployment slot of your tier (`409 deployment_limit_reached`; disabled
   deployments do not count).
3. Click **Copy Smart License Key**. The key starts with `jq_lic_` and is shown once: store it in your secret manager.
4. Give it to the server ([Install the licence and the Pro key](/docs/self-hosted/licence)) and start it.

The server then checks in every 15 minutes. Each check-in renews its licence and, for a licensed deployment, hands it a
JoobQ Pro key. The deployment's row shows when it last checked in, its reported number of accounts and its version.

## Rotate or disable a deployment

- **Rotate key** mints a new secret and a new licence key for the deployment, and makes its next renewal carry a fresh
  Pro key. Put the new key on the server and restart it. Use it when a key was lost or exposed.
- **Disable** stops the deployment: its tokens are revoked, the portal no longer renews its licence, and its server's
  console and `/api/v1` answer `402 paid_license_required` after the next check-in. Its slot is free again.

Every one of these actions is recorded in the organization's **Audit** page (`license.deployment.disable`, ...).

{% hint style="info" %}
Workers keep running when a licence lapses or a deployment is disabled: the server's SDK gateway (`/api/v1/sdk/*`) keeps
serving. See [Install the licence and the Pro key](/docs/self-hosted/licence).
{% endhint %}
