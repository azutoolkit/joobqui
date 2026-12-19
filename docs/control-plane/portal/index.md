# Control plane

> Maintainer documentation: these pages describe the portal (app.joobq.io) in more detail than the website. What a
> customer does on the portal (access, registering a server, licences, servers, Pro keys) is published in
> `docs/site/licensing/`; keep the two in step.

The control plane is the JoobQ portal, **[app.joobq.io](https://app.joobq.io/ui/)** (the console calls itself the License
Portal). It is where you buy a licence for self-hosted JoobQUI and approve the servers that connect to it: a server
connects itself (Sign in with JoobQ on its setup page or Licence card, a device code an admin approves on `/ui/connect`,
or an enrollment token), and nobody copies a key.
Your console, API, workers, Redis and data stay on your servers: the portal only issues and renews licences and Pro keys (a Pro key is used only by servers and workers built before 0.9.0),
and each licensed server checks in with it every 15 minutes.

The portal's pages are **Overview**, **Deployments & licensing**, **Members**, **Audit**, **Security** and
**Settings**. What happens on your own server (the setup page, connecting, the Pro key) is in [Self-hosted server](../../site/operate/index.md) and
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
    text tier "pro or enterprise"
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
licensed for Pro, a JoobQ Pro key (used only by builds before 0.9.0). The tables are those of <code>src/db/control_plane_schema.cr</code>; HEARTBEAT is the
check-in, not a table.</p>

| Page | What it covers |
|---|---|
| [Account and organization](./account.md) | Sign up, verify your email, sign in, choose an organization |
| [Licences and deployments](./deployments.md) | Buy a licence, approve a server's connect code, make enrollment tokens, disable a server |
| [Pro keys for builds before 0.9.0](./pro-keys.md) | The JoobQ Pro key the portal still issues for servers and workers built before 0.9.0, how it is bound to a licence, and how the trial works |
| [Admins, settings and audit](./organization.md) | The organization's admins, its name, its audit trail |
| [Portal security](./security.md) | Two-factor authentication for your portal account, automation clients |
