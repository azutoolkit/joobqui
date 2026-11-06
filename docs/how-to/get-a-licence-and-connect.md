---
description: >-
  Buy a self-hosted JoobQUI licence on the JoobQ portal, register your
  deployment, and give the licence key to your server.
icon: key
---

# Get a licence and connect your deployment

*How-to · JoobQUI*

The JoobQ portal at **https://app.joobq.io/ui/** is where you buy a self-hosted licence and register the deployment it is for. Your console, API and workers run on your own servers; the portal only issues and renews the licence.

## Prerequisites

- An organization **admin** account on the portal.
- The HTTPS origin people will use to reach your console, for example `https://queues.example.com`.
- A JoobQUI server you can restart (see [Deploy self-hosted JoobQUI](deploy-licensed-self-hosted.md)).

## Steps

1. Sign in to the portal and open **Self-Hosted License & Deployments**.
2. Choose a tier and click **Purchase _tier_ license**. Payment is a Stripe-hosted checkout; the page shows **Paid license active** once it is confirmed.
3. Under the deployments, enter the **Deployment HTTPS origin** exactly as people reach the console (for example `https://queues.example.com`) and a **Deployment label**, then click **Register deployment & mint Smart License Key**.
4. Click **Copy Smart License Key**. The key starts with `jq_lic_` and is shown once: store it in your secret manager.
5. Give the key to the server in one of these ways (not both of the first two):
   - `JOOBQUI_LICENSE`: the key itself;
   - `JOOBQUI_LICENSE_FILE`: a file that holds it (the Compose file in `deploy/` uses `/run/secrets/joobqui_license`);
   - a file at `/app/config/license.key`, or at `JOOBQUI_LICENSE_PATH`.
6. Restart the server.

## Verify

```sh
./joobqui-selfhosted license:status   # in the container image, ./joobqui is the same binary
```

It prints the active tier, the seat usage and the expiry. The server then sends a licence heartbeat to the portal every 15 minutes.

{% hint style="warning" %}
Lost the key? Click **Rotate key** on the deployment's row to mint a new one, replace it on the server and restart. Setting both `JOOBQUI_LICENSE` and `JOOBQUI_LICENSE_FILE` makes the server refuse the configuration.
{% endhint %}

## When the licence lapses

the queue, job, workflow and other operations routes of `/api/v1` (not sign-in, accounts, tokens or `/api/v1/license`) and `/metrics` answer `402 paid_license_required`; the SDK gateway (`/api/v1/sdk/*`) keeps serving, so your workers keep running jobs. Renew in the portal, then run `./joobqui-selfhosted license:refresh`, or wait for the next heartbeat.

## See also

- [Deploy self-hosted JoobQUI](deploy-licensed-self-hosted.md)
- [Configuration and environment variables](../reference/configuration-and-env-vars.md)
