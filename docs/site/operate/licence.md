# Licence and Pro key

What the two keys unlock is in [Licensing: Core and Pro](/evaluate/licensing). This page is how to install and renew them.

## The deployment licence

1. In the portal (app.joobq.io), **Self-Hosted License & Deployments**, register the deployment and mint its key
   (`jq_lic_...`): see [Licences and deployments](/control-plane/deployments).
2. Give it to the server as a file (`JOOBQUI_LICENSE_FILE=/run/secrets/joobqui_license`, a Docker secret) or as the value
   (`JOOBQUI_LICENSE`), not both. Without either the server reads `/app/config/license.key` (`JOOBQUI_LICENSE_PATH` names
   another file) when the image has one.
3. Check it: `./joobqui license:status` prints `eligible`, `status`, `tier`, the seats, `sso_allowed` and `paid_until`
   as JSON and exits with status 0 when the deployment is eligible, 1 otherwise.

The key is an RS256 JWT, verified **offline** against public keys pinned in the binary (`JOOBQUI_LICENSE_PUBLIC_KEYS`
overrides them, for key rotation or a staging portal). A key the server cannot verify is ignored and the deployment is
unlicensed. The server sends a heartbeat to the portal every 15 minutes and keeps the renewed key in Redis;
`./joobqui license:refresh` sends one now (and is audited as `license.refresh`). After one successful heartbeat, a portal
that cannot be reached does not end a paid period for up to 7 days after the last successful one (the grace is kept in
memory: a restarted server has none until it checks in again).

**When it lapses**, the console's operations routes of `/api/v1` (not sign-in, accounts, tokens, `/api/v1/license`,
`/api/v1/capabilities` or `/api/v1/openapi.json`) and `/metrics` answer `402 paid_license_required`. **The SDK gateway
(`/api/v1/sdk/*`) keeps serving**, so workers and producers keep running jobs and workflows. Renew in the portal, then
run `license:refresh` or wait for the next heartbeat.

## The JoobQ Pro key

A deployment connected to the portal gets its Pro key from the heartbeat: the server verifies it (a developer key is
refused in production), keeps it in Redis and sets `JOOBQ_PRO_LICENSE` in its own process for the engine. Without the
portal, set `JOOBQ_PRO_LICENSE` (or `JOOBQ_PRO_LICENSE_FILE`) yourself. Crystal workers that use JoobQ Pro need the key
in their own environment too.

The server builds its Pro objects when it starts. **Restart it after the first Pro key arrives** (for example after the
first heartbeat of a new deployment): until then the Pro routes answer `402 pro_required` or are not served.
`GET /api/v1/capabilities` shows `features.pro: true` once they are on.

<Screenshot name="settings" alt="The console's Settings page: the appearance setting, the connection, and the server versions and the capabilities the console read from GET /api/v1/capabilities." caption="Settings shows the capabilities the console read from GET /api/v1/capabilities; the Pro pages appear only when they are on (mock data)." />

| Kind of Pro key | Where it runs | How long |
|---|---|---|
| Paid | anywhere | until its expiry, set by the portal |
| Trial | anywhere | 14 days, once per organization |
| Developer (free) | anywhere except production (`CRYSTAL_ENV` or `JOOBQ_ENV` is `production`) | until its expiry |

Trial and developer keys come from the portal's **Deployments & licensing** page: see
[Trial and developer Pro keys](/control-plane/pro-keys). When the portal returns no usable Pro key at a heartbeat (the
deployment is unpaid or its Pro entitlement is revoked), the server clears the key it stored, and the next start comes up
without Pro. Core keeps working throughout.
