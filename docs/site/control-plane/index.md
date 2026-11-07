# Control plane

The control plane is the JoobQ portal, **[app.joobq.io](https://app.joobq.io/ui/)** (the console calls itself the License
Portal). It is where you buy a licence for self-hosted JoobQUI, register the deployments it covers, and get their keys.
Your console, API, workers, Redis and data stay on your servers: the portal only issues and renews licences and Pro keys,
and each licensed server checks in with it every 15 minutes.

The portal's pages are **Overview**, **Deployments & licensing**, **Organization admins**, **Audit**, **Security** and
**Settings**. What you do with the keys on your own server is in [Self-hosted server](/operate/) and
[Licence and Pro key](/operate/licence).

::: info
At this release the portal does not connect to your Redis or run anything in your network: there is no environment
onboarding or operations agent for customers. Queues and workflows are operated from your self-hosted console.
:::

| Page | What it covers |
|---|---|
| [Account and organization](./account.md) | Sign up, verify your email, sign in, choose an organization |
| [Licences and deployments](./deployments.md) | Buy a licence, register a deployment's origin, copy, rotate or disable its key |
| [Trial and developer Pro keys](./pro-keys.md) | Where a JoobQ Pro key comes from, and how to use one without a licensed deployment |
| [Admins, settings and audit](./organization.md) | The organization's admins, its name, its audit trail |
| [Portal security](./security.md) | Two-factor authentication for your portal account, automation clients |
