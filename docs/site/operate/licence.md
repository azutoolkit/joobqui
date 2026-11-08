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

A deployment connected to the portal gets its Pro key when it checks in, and the server uses it for the engine. Without
the portal, set `JOOBQ_PRO_LICENSE` (or `JOOBQ_PRO_LICENSE_FILE`) yourself. Crystal workers that use JoobQ Pro need the
key in their own environment too.

**Restart the server after the first Pro key arrives** (for example after the first check-in of a new deployment): until
then the Pro routes answer `402 pro_required` or are not served. `GET /api/v1/capabilities` shows `features.pro: true`
once they are on.

<Screenshot name="settings" alt="The console's Settings page: the appearance setting, the connection, and the server versions and the capabilities the console read from GET /api/v1/capabilities." caption="Settings shows the capabilities the console read from GET /api/v1/capabilities; the Pro pages appear only when they are on (mock data)." />

| Kind of Pro key | Where it runs | How long |
|---|---|---|
| Paid | anywhere | until its expiry, set by the portal |
| Trial | anywhere | 14 days, once per organization |
| Developer (free) | development only: not licensed for production | until its expiry |

Trial and developer keys come from the portal's **Deployments & licensing** page. When the deployment is unpaid or its
Pro entitlement is revoked, the server drops its Pro key and the next start comes up without Pro. Core keeps working
throughout.
