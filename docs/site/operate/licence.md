# Licence and Pro key

This page is what an operator does **on the server**. The whole picture, and everything done on the portal (buying a
licence, approving a server, enrollment tokens, disabling a server, trial keys), is in [Licensing](/licensing/).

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
   button reads **Approve and reconnect**: once this server has fetched its licence, the old one stops being licensed
   (its Pro key stops too). A code that is not approved, or approved but never collected, changes nothing.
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

**JoobQ Pro after a lapse.** The Pro key is separate and is checked by joobq-pro itself. It is renewed every 15 minutes,
lasts at most 8 days (`JOOBQUI_PRO_KEY_TTL_DAYS`) and never beyond the paid-through date plus the grace period. Two
things can happen to it:

- **It stops being renewed and expires by itself.** That is what happens when the licence is unpaid, and on a server
  that cannot reach the portal: the server keeps the last key it has, for itself and its workers. A paid key is
  honoured for 7 more days after its expiry, restarts included, with a warning in the log at each start. A trial key
  has no such grace. After that the key has lapsed.
- **The server drops it at once.** That happens when the server is disabled in the portal, when the portal refuses the
  server's credentials, and when a successful check-in brings no key (the portal withdrew it). The server then has no
  key: every Pro route answers `402 pro_required`, rate limits and the two release modes of unique jobs included. Core
  keeps working.

On a lapsed key no job fails because of the licence:

- **Still works:** workflow runs in flight finish, child runs and continue-as-new included; signals, cancels and reads;
  rate limits, unique jobs in every mode, and timeouts.
- **Refused with `402 pro_required`** (the message says when the key expired): starting a workflow run; creating,
  changing, resuming, triggering or backfilling a workflow schedule; creating a batch; the Pro metrics and alerting.
- **Workflow schedules do not fire** while the key is lapsed, and they are kept. When a valid key is back, fire times
  still inside the schedule's catch-up window (60 seconds by default) run; older ones count as missed, and a backfill
  runs them.

The console keeps its workflow pages and shows a banner, and `GET /api/v1/capabilities` reports
`features.pro_lapsed: true`. The server works these out when it starts: a server that was running when its key lapsed
keeps reporting `pro: true` (its calls are refused correctly all the same), and after a renewal the banner stays until
the web process is restarted.

## The JoobQ Pro key

A licensed deployment gets its paid Pro key when it checks in, and the server uses it for the engine. **A Pro key works
only for the deployment and organization it was issued to**: a key from another organization, or another deployment's
paid key, is ignored and the server logs a line.

- **A key set by hand** in `JOOBQ_PRO_LICENSE` (or `JOOBQ_PRO_LICENSE_FILE`) is used only if it belongs to the licence,
  which in practice means your organization's trial key. You rarely need it: the paid key arrives by itself.

**A new deployment has Pro from its first start**: when the server has no Pro key yet, it checks in with the portal
before it starts its Pro features (it waits up to 10 seconds; when the portal answers later the web process starts
without Pro until it is restarted). If Pro is bought after the server started, restart the
web process once. A trial key set by hand is
read when a process starts, so restart the processes you set it on. `GET /api/v1/capabilities` shows `features.pro: true` once Pro is on.

<Screenshot name="settings" alt="The console's Settings page on its Licence tab: the licence is active on the Pro tier, with the organization, the deployment id, the address, the last check-in four minutes ago, signed check-ins, and Reconnect and Disconnect buttons." caption="Settings → Licence on the server: what it is connected to, and when it last checked in (mock data)." />

| Kind of Pro key | Where it runs | How long |
|---|---|---|
| Paid | the licensed deployment it was issued to | 8 days by default (it was 30), never past the paid period plus 7 days; renewed with each check-in. A key that is no longer renewed is honoured 7 more days after it expires, then refuses only new Pro work |
| Trial | the deployments of the organization it was issued to; a server that was never connected can run on it alone | 14 days, once per organization, no grace |

The trial key comes from **Start 14-day trial** on the portal's **Deployments & licensing** page. There are no free or
developer Pro keys: the free offering is the open-source JoobQ Core library. A new server can run on the trial key
alone, without a licence: see [Try a server on the trial key](/licensing/pro-keys#try-a-server-on-the-trial-key). When
the deployment is disabled or its Pro entitlement is withdrawn, the server drops its Pro key and the next start comes
up without Pro; an unpaid licence keeps the key until it runs out, as described above. Core keeps working throughout.

## Several instances of one server

Replicas and blue/green deploys of one server share its licence, and must share its data volume. Every process on one
volume reports the same installation, so restarts and replicas count once. Each tier expects a number of installations
running at the same time (Pro 2, Enterprise any); more than that, seen on two check-ins in a row, is shown on
the portal's licensing page and mailed to your admins once a day. Check-ins are not refused. If your deployment needs
more instances, ask us to raise the limit.
