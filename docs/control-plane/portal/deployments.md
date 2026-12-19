# Licences and deployments

Everything here is on the portal's **Deployments & licensing** page (the **Self-Hosted License & Deployments** panel).
Every organization member can read it; buying, connecting servers, enrollment tokens and disabling need an organization admin.

## Buy a licence

| Tier | Seats (active accounts on a deployment) | Deployments | Single sign-on |
|---|---|---|---|
| Pro | unlimited | 1 (more by request: <!--price:pro.extraMonthly-->$75<!--/price--> a month or <!--price:pro.extraYearly-->$750<!--/price--> a year each) | no |
| Enterprise | unlimited | 10 (more by quote) | yes |

Choose a tier and, for Pro, a billing period (monthly <!--price:pro.monthly-->$149<!--/price--> or yearly <!--price:pro.yearly-->$1,490<!--/price-->), then click **Purchase _tier_ license**.
Payment is through a Stripe-hosted checkout (taxes are added there where they apply); Enterprise (<!--price:enterprise.yearly-->$9,000<!--/price--> a year) is
sold by contact (**Contact sales**) unless the portal offers it. Extra Pro deployments are added by the JoobQ team on request. The panel shows **Paid
license active** once Stripe has confirmed the payment. **Upgrade or change plan** opens Stripe's billing portal, where
you switch plans or cancel; a cancelled licence runs to the end of the paid period.

If a renewal fails, the licence stays active for 7 days from the start of the unpaid period, then stops. A refund or a
dispute ends it at once.

## Connect a server

There is no key to copy. A server connects itself:

1. On the server's setup page, **Sign in with JoobQ** (or `joobqui-selfhosted connect --url https://...` on the host)
   shows a short code such as `WDJB-MJHT`, valid 10 minutes.
2. Open **Connect a server** (`/ui/connect`; the server's **Open JoobQ** button fills the code in) as an organization
   admin signed in yourself. Look the code up: the page shows the name and address the server declared, the address the
   request came from, its version, and whether it reconnects the server already at that address.
3. **Approve** (or **Deny**). The server collects its licence at its next poll; only then is the deployment registered
   (it needs an active paid licence and a free slot of your tier, `409 deployment_limit_reached`; disabled deployments
   do not count). Approving a reconnect gives the new server new credentials and the old one stops being licensed.

Only approve a code your own server shows you. Every connect, reconnect and enrollment is mailed to all admins of the
organization.

## Enrollment tokens

For unattended installs, create a token under **Enrollment tokens**: a name, optionally the one address it may connect,
how long it lasts (1 to 168 hours, default 24) and how many servers it may connect (1 to 10, default 1). The token
(`jq_enroll_...`) is shown once; give it to the server as `JOOBQUI_ENROLLMENT_TOKEN` with `JOOBQUI_PUBLIC_URL`, and the
server connects itself when it starts. The list shows each token's first characters, its uses and expiry; **Revoke**
stops it. A token connects servers to this organization only; it signs nobody in.

The server then checks in every 15 minutes. Each check-in renews its licence and, for a licensed deployment, hands it a
JoobQ Pro key, which only a server or worker built before 0.9.0 uses ([Pro keys](./pro-keys.md)). The deployment's row shows when it last checked in, its reported number of accounts, its version,
**Signed** when its check-ins are signed with its own key, and **Flagged** when more instances than the licence expects
(or more than one network) checked in within the last hour; a banner above says which.

## Disable a deployment

- **Disable** stops the deployment: its tokens are revoked, the portal no longer renews its licence, and its server's
  console and `/api/v1` answer `402 paid_license_required` after its next check-in. Its slot is free again. To replace
  a server's credentials (a copy of its data volume is running somewhere), connect it again: the reconnect ends the old
  credentials.

Every one of these actions is recorded in the organization's **Audit** page (`license.device.approve`, `license.deployment.connect`, `license.deployment.reconnect`, `license.enrollment_token.create`, `license.deployment.disable`, ...).

::: info
Workers keep running when a licence lapses or a deployment is disabled: the server's SDK gateway (`/api/v1/sdk/*`) keeps
serving. See [Licence and Pro key](../../site/operate/licence.md).
:::
