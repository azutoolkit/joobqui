# Licence

This page is what an operator does **on the server**. The whole picture, and everything done on the portal (buying a
licence, approving a server, enrollment tokens, disabling a server, the trial), is in [Licensing](/licensing/).

## The deployment licence

There is no licence key to copy. The server connects itself to your organization at app.joobq.io, in one of three ways.

**From the setup page (device code).**

1. Start the server with a volume at `/data` (see [Self-hosted server](./deploy/index.md#the-setup-page)). Until it
   has a licence it prints a one-time setup code in its log ("JoobQ is not set up yet ...") and serves a setup page.
2. Open the server, enter the setup code, enter its public address (`https://...`) and choose **Sign in with JoobQ**.
   The page shows a short code such as `WDJB-MJHT` (it is printed in the server's log too) and an **Open JoobQ** button.
3. At app.joobq.io, as an admin of an organization with a paid self-hosted licence, open **Connect a server** (the
   button does it for you), check the server's name, address and the address the request came from, and choose
   **Approve**. The server fetches its licence itself within a few seconds and keeps it, encrypted, in `/data`, with a
   key of its own that signs its check-ins. If the organization already has an active server at that address, the
   button reads **Approve and reconnect**: once this server has fetched its licence, the old one stops being licensed.
   A code that is not approved, or approved but never collected, changes nothing.
4. Check it: `./joobqui license:status` prints `eligible`, `status`, `tier`, the seats, `sso_allowed` and `paid_until`
   as JSON and exits with status 0 when the deployment is eligible, 1 otherwise.

::: warning Only approve a code your own server is showing you
Approving a code connects whichever server asked for it to your organization. Never approve a code someone sent you.
Every connect is mailed to all admins of the organization; if one is not yours, disable it on the licensing page.
:::

The browser does not need to reach the server for this, only the server needs to reach app.joobq.io. The code expires
after 10 minutes; **Get a new code** starts again.

**To disconnect** a server: `./joobqui disconnect --yes` (or **Disconnect** on the Licence card) disables it on the
portal and removes its licence; an admin of the organization can also disable it on the portal's licensing page. If the
portal no longer accepts the server's credentials (it was disabled or replaced already), `--force` removes the licence
from the server anyway. A refusal for the server's clock is different: the message says how far off the clock is; fix
the host's time (NTP) and run it again (see [Troubleshooting](/troubleshooting/licence#disconnect-says-the-clock-is-off)).

**From the console**, once the server runs: the **Licence** card on the **Settings** page shows the organization, tier
and last check-in, and has **Reconnect** (the same short code, for a server whose licence was disconnected or must be
renewed; the server restarts by itself to use the new licence) and **Disconnect** (the same as `disconnect --yes`). See
[Settings in the console](./configuration.md#the-licence-card).

**From a terminal**, when no browser can open the server: `./joobqui connect --url https://jobs.example.com` (in the container: `docker compose ... exec app ./joobqui connect --url ...`)
prints the code and the link, waits until an admin approved it and saves the licence. `--reconnect` connects a server
that already has a licence again.

**Unattended, with an enrollment token.** An admin creates an enrollment token on the portal's **Deployments &
licensing** page and the server connects itself at start, with no sign-in: see
[Unattended install](./deploy/unattended.md).

The server checks in with the portal every 15 minutes to renew the licence; `./joobqui license:refresh` checks in now
(and is audited as `license.refresh`). If the portal cannot be reached, a paid period is not ended for up to 7 days after
the last successful check-in.

**Back up `/data` with the database.** It holds the licence and the secrets the server generated (two-factor secrets,
notification-channel secrets, payload sealing keys). If it is lost, start the server and connect it again to get a
licence; the generated secrets cannot be recovered (see [Upgrading and backups](./upgrading.md)).

**When it lapses**, the console's operations routes of `/api/v1` (not sign-in, accounts, tokens, `/api/v1/license`,
`/api/v1/capabilities` or `/api/v1/openapi.json`) and `/metrics` answer `402 paid_license_required`. **The SDK gateway
(`/api/v1/sdk/*`) keeps serving**, so workers and producers keep running jobs and workflows. Renew in the portal, then
run `license:refresh` or wait for the next check-in.

<Screenshot name="settings" alt="The console's Settings page on its Licence tab: the licence is active on the Pro tier, with the organization, the deployment id, the address, the last check-in four minutes ago, signed check-ins, and Reconnect and Disconnect buttons." caption="Settings → Licence on the server: what it is connected to, and when it last checked in (mock data)." />

**The trial** starts with **Start 14-day trial** on the portal's **Deployments & licensing** page and licenses one
server, which connects like a paid one: see [Run a server on the trial](/licensing/pro-keys#run-a-server-on-the-trial).

## JoobQ Pro and the licence

JoobQ Pro needs no key on a server at 0.9.0 or later: workflows, batches, rate limits, the unique-job release modes,
latency percentiles and alerts are always available, and no route answers `402 pro_required`. A lapsed licence locks
the console as described above; the SDK gateway keeps serving workflows, batches and rate limits as it does jobs.

The portal still sends a JoobQ Pro key with each check-in. The server stores it and passes it on to workers that joined
by token, because a worker built before 0.9.0 needs it; nothing else uses it, and you never copy it. A server before
0.9.0 needs the key itself: see [JoobQ Pro keys for servers before 0.9.0](/licensing/pro-keys#servers-before-0-9-0)
and, for a key that is no longer renewed, [When a key expires](/licensing/pro-keys#when-a-key-expires).

## Several instances of one server

Replicas and blue/green deploys of one server share its licence, and must share its data volume. Every process on one
volume reports the same installation, so restarts and replicas count once. Each tier expects a number of installations
running at the same time (Pro 2, Enterprise any); more than that, seen on two check-ins in a row, is shown on
the portal's licensing page and mailed to your admins once a day. Check-ins are not refused. If your deployment needs
more instances, ask us to raise the limit.
