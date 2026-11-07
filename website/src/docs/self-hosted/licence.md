---
description: Give the server its deployment licence (jq_lic_...) and its JoobQ Pro key, check them, and renew them.
---

# Install the licence and the Pro key

*Self-hosted · Pro · JoobQUI*

A self-hosted server deals with two keys. Both are checked offline, against public keys built into the binary: no call to
the portal decides whether a request is served.

| Key | From | Unlocks |
| --- | --- | --- |
| Deployment licence (`jq_lic_...`) | The portal: [register the deployment](../control-plane/deployments.md) | The server itself: it does not start without one. Then the console and `/api/v1`, and single sign-on on the Team and Enterprise tiers |
| JoobQ Pro key (`JOOBQ_PRO_LICENSE`) | The licence heartbeat of a registered deployment, or the portal ([trial and developer keys](../control-plane/pro-keys.md)) | Every Pro feature: workflows, alerts, rate limiting, the unique-job release modes, workflow schedules |

## The deployment licence

1. Give the key to the server as a file (`JOOBQUI_LICENSE_FILE=/run/secrets/joobqui_license`, a Docker secret; the
   Compose file does this) or as the value (`JOOBQUI_LICENSE`), not both: with both set the server refuses to start
   (`ambiguous_license_configuration`). Without either it reads `/app/config/license.key` (`JOOBQUI_LICENSE_PATH` names
   another file) when the image has one.
2. Start the server, then check the licence:

   ```sh
   ./joobqui license:status
   ```

   It prints `eligible`, `status`, `tier`, the seats, `sso_allowed` and `paid_until` as JSON, and exits with status 0
   when the deployment is eligible, 1 otherwise.

The server sends a heartbeat to the portal every 15 minutes and keeps the renewed key in Redis; `./joobqui license:refresh`
sends one now (recorded in the audit log as `license.refresh`). The heartbeat reports the deployment's origin, its number
of active accounts, its version, and the worker count and Pro features it uses.

**If the portal cannot be reached**, a server that has checked in since it started keeps its licence for up to 7 days
after its last successful heartbeat, as long as the paid period lasts. A server that has not checked in since it started
gets no such grace.

**When the licence lapses** (unpaid, expired, or the deployment disabled in the portal), the console's operations
routes of `/api/v1` (not sign-in, accounts, tokens, `/api/v1/license`, `/api/v1/capabilities` or
`/api/v1/openapi.json`) and `/metrics` answer `402 paid_license_required`. The SDK gateway (`/api/v1/sdk/*`) keeps
serving, so workers and producers keep running jobs. Renew in the portal, then run `license:refresh` or wait for the next
heartbeat.

## The Pro key

A registered deployment gets its Pro key with the licence heartbeat: the server verifies it, keeps it in Redis and sets
`JOOBQ_PRO_LICENSE` in its own process for the workflow engine. Without the portal (a trial or developer key), set
`JOOBQ_PRO_LICENSE`, or `JOOBQ_PRO_LICENSE_FILE`, yourself. Crystal workers that use JoobQ Pro need the key in their own
environment too.

{% hint style="warning" %}
**Restart the server after the first Pro key arrives**, for example after the first heartbeat of a new deployment. The
server builds its Pro objects (the workflow engine client, the alert manager, workflow schedules) when it starts, from the
key it has then. `GET /api/v1/capabilities` shows `features.pro: true` once they are on.
{% endhint %}

| Kind of Pro key | Where it runs | How long |
| --- | --- | --- |
| Paid (from the heartbeat) | anywhere | until its expiry, set by the portal and renewed by the heartbeat |
| Trial | anywhere | 14 days, once per organization |
| Developer (free) | anywhere except production (`CRYSTAL_ENV` or `JOOBQ_ENV` is `production`) | until its expiry |

When the portal returns no usable Pro key at a heartbeat (the deployment is unpaid or its Pro entitlement is revoked),
the server clears the key it stored, and the next start comes up without Pro. Core keeps working throughout: see
[What runs without a Pro key](core-and-pro.md).
