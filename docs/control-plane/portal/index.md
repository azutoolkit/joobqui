# Control plane

> Maintainer documentation: these pages describe the portal (app.joobq.io) and are not published on the website. They
> were moved here from `docs/site/control-plane/`; the public site keeps one sentence on getting a licence key.

The control plane is the JoobQ portal, **[app.joobq.io](https://app.joobq.io/ui/)** (the console calls itself the License
Portal). It is where you buy a licence for self-hosted JoobQUI, register the deployments it covers, and get their keys.
Your console, API, workers, Redis and data stay on your servers: the portal only issues and renews licences and Pro keys,
and each licensed server checks in with it every 15 minutes.

The portal's pages are **Overview**, **Deployments & licensing**, **Members**, **Audit**, **Security** and
**Settings**. What you do with the keys on your own server is in [Self-hosted server](../../site/operate/index.md) and
[Licence and Pro key](../../site/operate/licence.md).

::: info
At this release the portal does not connect to your Redis or run anything in your network: there is no environment
onboarding or operations agent for customers. Queues and workflows are operated from your self-hosted console.
:::

## How the pieces relate

```mermaid
erDiagram
  ORGANIZATION ||--o{ MEMBERSHIP : "has members (viewer, operator, admin)"
  ACCOUNT ||--o{ MEMBERSHIP : "belongs to organizations"
  ORGANIZATION ||--o| BILLING_ACCOUNT : "holds the licence"
  ORGANIZATION ||--o{ LICENSED_DEPLOYMENT : "registers"
  LICENSED_DEPLOYMENT ||--o{ HEARTBEAT : "checks in every 15 min"
  BILLING_ACCOUNT {
    text tier "starter, team or enterprise"
    int max_users "seats"
    int max_deployments "deployment slots"
    bool sso_allowed "single sign-on"
    time paid_until "end of the paid period"
  }
  LICENSED_DEPLOYMENT {
    text name "the deployment label"
    text origin "its HTTPS origin, unique per organization"
    time disabled_at "set by Disable"
    time last_heartbeat_at "its last check-in"
    int reported_users "accounts it reported"
  }
  HEARTBEAT {
    text licence_key "jq_lic_..., renewed"
    text pro_key "when the deployment is licensed for Pro"
  }
```

<p class="diagram-caption">An organization holds one licence (its tier, seats, deployment slots and paid period) and
registers deployments under it; each deployment's server checks in and gets back a renewed licence key and, when it is
licensed for Pro, a JoobQ Pro key. The tables are those of <code>src/db/control_plane_schema.cr</code>; HEARTBEAT is the
check-in, not a table.</p>

| Page | What it covers |
|---|---|
| [Account and organization](./account.md) | Sign up, verify your email, sign in, choose an organization |
| [Licences and deployments](./deployments.md) | Buy a licence, register a deployment's origin, copy, rotate or disable its key |
| [Trial and paid Pro keys](./pro-keys.md) | Where a JoobQ Pro key comes from, how it is bound to a licence, and how to use the trial key |
| [Admins, settings and audit](./organization.md) | The organization's admins, its name, its audit trail |
| [Portal security](./security.md) | Two-factor authentication for your portal account, automation clients |
