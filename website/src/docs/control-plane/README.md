---
description: The JoobQ portal at app.joobq.io: your account and organization, licences, self-hosted deployments, Pro keys and the portal's own security.
---

# Control plane

The control plane is the JoobQ portal, **https://app.joobq.io/ui/** (the console calls itself the License Portal). It is
where you buy a licence for self-hosted JoobQUI, register the deployments it covers, and get their keys. Your console,
API, workers, Redis and data stay on your servers: the portal only issues and renews licences and Pro keys, and each
licensed server checks in with it every 15 minutes.

The portal's pages are **Overview**, **Deployments & licensing**, **Organization admins**, **Audit**, **Security** and
**Settings**. What you do with the keys on your own server is in [Self-hosted](/docs/self-hosted).

{% hint style="info" %}
At this release the portal does not connect to your Redis or run anything in your network: there is no environment
onboarding or operations agent for customers. Queues and workflows are operated from your self-hosted console.
{% endhint %}

## Getting Started

* [Create an account and an organization](account.md) · JoobQUI

## Licences and deployments

* [Buy a licence and register deployments](deployments.md) · JoobQUI
* [Get a trial or developer Pro key](pro-keys.md) · Pro · JoobQUI

## Your organization

* [Manage admins and settings](organization.md) · JoobQUI
* [Secure your portal account](security.md) · JoobQUI
