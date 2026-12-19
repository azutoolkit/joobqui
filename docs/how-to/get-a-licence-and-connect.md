---
description: >-
  Buy a self-hosted JoobQUI licence on the JoobQ portal and connect your
  server to it with Sign in with JoobQ: no key to copy.
icon: key
---

# Get a licence and connect your deployment

*How-to · JoobQUI*

The JoobQ portal at **https://app.joobq.io/ui/** is where you buy a self-hosted licence. Your console, API and workers run on your own servers; the portal only issues and renews the licence. There is no licence key to copy or paste: the server connects itself when an admin chooses **Sign in with JoobQ** on its setup page.

## Prerequisites

- An organization **admin** account on the portal.
- The HTTPS address people will use to reach your console, for example `https://queues.example.com`, with a TLS proxy in front of the server.
- A JoobQUI server started with a volume at `/data` (see [Deploy self-hosted JoobQUI](deploy-licensed-self-hosted.md)).

## Steps

1. Sign in to the portal and open **Deployments & licensing**. Choose a tier and click **Purchase _tier_ license**. Payment is a Stripe-hosted checkout; the page shows **Paid license active** once it is confirmed.
2. Start the server. Until it has a licence it prints a one-time setup code in its log (`JoobQ is not set up yet ...`) and serves a setup page; the code changes on every restart until setup is finished.
3. Open the server at its HTTPS address and enter the code. (The setup page itself is plain HTTP: open it through your TLS proxy or from a trusted network.)
4. Enter the public address and choose **Sign in with JoobQ**. The page shows a short code (also printed in the server's log) and an **Open JoobQ** button.
5. On app.joobq.io's **Connect a server** page, as an organization admin, check the server's name, address and the address the request came from, and choose **Approve** (only approve a code your own server shows you). The server, polling the portal, then fetches its licence and keeps it, with a key of its own that signs its check-ins, in its encrypted settings file in `/data`; only then does the portal register it. If the organization already has an active server at that address, the page says so and the button reads **Approve and reconnect**: reconnecting gives this server new credentials and the old one stops being licensed. Every connect is mailed to the organization's admins.

Without a browser near the server, `./joobqui-selfhosted connect --url https://queues.example.com` prints the code and waits. For unattended installs, create an **Enrollment token** on the licensing page and start the server with `JOOBQUI_ENROLLMENT_TOKEN` and `JOOBQUI_PUBLIC_URL`: it connects itself with no setup page (with the connections in its environment too). The token is a secret, single use and 24 hours by default.
6. If the server is not configured by its environment, the setup page then asks for Redis and PostgreSQL (**Test** checks them). **Save and start** restarts it into the console.

The server appears under **Connected self-hosted servers** on the portal's **Deployments & licensing** page.

## Verify

```sh
./joobqui-selfhosted license:status   # in the container image, ./joobqui is the same binary
```

It prints the active tier, the seat usage and the expiry. The server then checks in with the portal every 15 minutes (renewals, revocation, and the Pro key that only workers built before 0.9.0 use); if the portal cannot be reached, a paid period is not ended for up to 7 days after the last successful check-in.

{% hint style="warning" %}
Back up `/data` with the database. It holds the licence and the secrets the server generated (two-factor secrets, notification-channel secrets, payload sealing keys). If it is lost, connect the server again to get a new licence; the generated secrets cannot be recovered.
{% endhint %}

## Disconnect a server

An organization admin clicks **Disable** on the server's row in **Deployments & licensing**. The server stops being licensed at its next check-in.

## Sign-in for your team

Members of the organization can use **Sign in with JoobQ** on the console's login page; their role on the server is their portal role (viewer, operator or admin). Local accounts on the server keep working beside it.

## When the licence lapses

The queue, job, workflow and other operations routes of `/api/v1` (not sign-in, accounts, tokens or `/api/v1/license`) and `/metrics` answer `402 paid_license_required`; the SDK gateway (`/api/v1/sdk/*`) keeps serving, so your workers keep running jobs. Renew in the portal, then run `./joobqui-selfhosted license:refresh`, or wait for the next heartbeat.

## See also

- [Deploy self-hosted JoobQUI](deploy-licensed-self-hosted.md)
- [Configuration and environment variables](../reference/configuration-and-env-vars.md)
