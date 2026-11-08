# Licence and Pro key

What the two keys unlock is in [Licensing: Core and Pro](/evaluate/licensing). This page is how to install and renew them.

## The deployment licence

There is no licence key to copy. The server connects itself to your organization at app.joobq.io:

1. Start the server with a volume at `/data` (see [Self-hosted server](./index.md#first-start-the-setup-page)). Until it
   has a licence it prints a one-time setup code in its log ("JoobQ is not set up yet ...") and serves a setup page.
2. Open the server, enter the code, enter its public address (`https://...`) and choose **Sign in with JoobQ**.
3. Sign in at app.joobq.io as an admin of an organization with a paid self-hosted licence and confirm **Connect this
   server**. The portal registers the server as a deployment and sends you back; the server fetches its licence itself
   and keeps it, encrypted, in `/data`. If the organization already has an active server at that address, the button
   reads **Reconnect this server**: once this server has fetched its licence, the old one stops being licensed (its Pro
   key stops too). A connect page that is not finished changes nothing.
4. Check it: `./joobqui license:status` prints `eligible`, `status`, `tier`, the seats, `sso_allowed` and `paid_until`
   as JSON and exits with status 0 when the deployment is eligible, 1 otherwise.

The server checks in with the portal every 15 minutes to renew the licence; `./joobqui license:refresh` checks in now
(and is audited as `license.refresh`). If the portal cannot be reached, a paid period is not ended for up to 7 days after
the last successful check-in. To disconnect a server, an admin of the organization disables it on the portal's
licensing page.

**Back up `/data` with the database.** It holds the licence and the secrets the server generated (two-factor secrets,
notification-channel secrets, payload sealing keys). If it is lost, start the server and sign in with JoobQ again to get a
licence; the generated secrets cannot be recovered.

**When it lapses**, the console's operations routes of `/api/v1` (not sign-in, accounts, tokens, `/api/v1/license`,
`/api/v1/capabilities` or `/api/v1/openapi.json`) and `/metrics` answer `402 paid_license_required`. **The SDK gateway
(`/api/v1/sdk/*`) keeps serving**, so workers and producers keep running jobs and workflows. Renew in the portal, then
run `license:refresh` or wait for the next check-in.

## The JoobQ Pro key

A licensed deployment gets its paid Pro key when it checks in, and the server uses it for the engine. **A Pro key works
only for the deployment and organization it was issued to**: a key from another organization, or another deployment's
paid key, is ignored and the server logs a line.

- **`joobqui-selfhosted --worker` processes** get the key from the web process, which keeps the current one in Redis;
  they look for it every minute until they have one, then every 15 minutes. Run workers with the same `/data` volume
  and environment as the web process: without the saved licence a worker runs Core only.
- **A key set by hand** in `JOOBQ_PRO_LICENSE` (or `JOOBQ_PRO_LICENSE_FILE`) is used only if it belongs to the licence,
  which in practice means your organization's trial key. You rarely need it: the paid key arrives by itself.

**A new deployment has Pro from its first start**: when the server has no Pro key yet, it checks in with the portal
before it starts its Pro features (it waits up to 10 seconds; when the portal answers later the web process starts
without Pro until it is restarted, while workers pick the key up by themselves). If Pro is bought after the server started, restart the
web process once; `--worker` processes pick the paid key up by themselves within a minute. A trial key set by hand is
read when a process starts, so restart the processes you set it on. `GET /api/v1/capabilities` shows `features.pro: true` once Pro is on.

<Screenshot name="settings" alt="The console's Settings page: the appearance setting, the connection, and the server versions and the capabilities the console read from GET /api/v1/capabilities." caption="Settings shows the capabilities the console read from GET /api/v1/capabilities; the Pro pages appear only when they are on (mock data)." />

| Kind of Pro key | Where it runs | How long |
|---|---|---|
| Paid | the licensed deployment it was issued to | until its expiry, set by the portal; renewed with each check-in |
| Trial | the deployments of the organization it was issued to | 14 days, once per organization |

The trial key comes from **Start 14-day trial** on the portal's **Deployments & licensing** page. There are no free or
developer Pro keys: the free offering is the open-source JoobQ Core library. When the deployment is unpaid or its
Pro entitlement is revoked, the server drops its Pro key and the next start comes up without Pro. Core keeps working
throughout.
