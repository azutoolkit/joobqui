# Licence and Pro key

What the two keys unlock is in [Licensing: Core and Pro](/evaluate/licensing). This page is how to install and renew them.

## The deployment licence

1. Sign in at [app.joobq.io](https://app.joobq.io/ui/), buy a licence, register your deployment and copy its key
   (`jq_lic_...`).
2. Give it to the server as a file (`JOOBQUI_LICENSE_FILE=/run/secrets/joobqui_license`, a Docker secret) or as the value
   (`JOOBQUI_LICENSE`), not both. You can also mount the key file at `/app/config/license.key` in the container
   (`JOOBQUI_LICENSE_PATH` names another file).
3. Check it: `./joobqui license:status` prints `eligible`, `status`, `tier`, the seats, `sso_allowed` and `paid_until`
   as JSON and exits with status 0 when the deployment is eligible, 1 otherwise.

A key the server cannot verify is ignored and the deployment is unlicensed. The server checks in with the portal every 15
minutes to renew the key; `./joobqui license:refresh` checks in now (and is audited as `license.refresh`). If the portal
cannot be reached, a paid period is not ended for up to 7 days after the last successful check-in.

**When it lapses**, the console's operations routes of `/api/v1` (not sign-in, accounts, tokens, `/api/v1/license`,
`/api/v1/capabilities` or `/api/v1/openapi.json`) and `/metrics` answer `402 paid_license_required`. **The SDK gateway
(`/api/v1/sdk/*`) keeps serving**, so workers and producers keep running jobs and workflows. Renew in the portal, then
run `license:refresh` or wait for the next check-in.

## The JoobQ Pro key

A licensed deployment gets its paid Pro key when it checks in, and the server uses it for the engine. **A Pro key works
only for the deployment and organization it was issued to**: a key from another organization, or another deployment's
paid key, is ignored and the server logs a line.

- **`joobqui-selfhosted --worker` processes** get the key from the web process, which keeps the current one in Redis;
  they look for it every minute until they have one, then every 15 minutes. Give each worker the same licence key as
  the web process (`JOOBQUI_LICENSE` or `JOOBQUI_LICENSE_FILE`): without it a worker runs Core only.
- **Pro needs a licence key** (`JOOBQUI_LICENSE`, `JOOBQUI_LICENSE_FILE` or the key file in the image); a deployment
  still configured with the older `JOOBQUI_SAAS_*` settings runs Core only.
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
