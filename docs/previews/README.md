# DaisyUI console preview

Captured from the **production image served by Azu** on 2026-10-31. The new Nuxt 4
console uses DaisyUI 5.7.50 with original AI-Ops-style dark/light themes. Data is
synthetic and visibly marked DEMO MODE; no customer connection is made.

- [Fleet — dark](phase4-fleet-dark.png)
- [Fleet — light](phase4-fleet-light.png)
- [Read-only workflow explorer](phase4-workflow.png)
- [Mobile fleet view](phase4-mobile.png)
- [Live connection form after a refused private endpoint](phase4-connect-live.png)

Use workspace port **4000**, route `/ui/?demo=1`, to preview the actual production
SPA. The source development preview uses port **3100**, route `/?demo=1`.
Both remain running. These local ports are not a public deployment.

The workflow explorer supports pan/zoom, fit, minimap, node inspection and
keyboard-accessible step details. The connection wizard is read-only in demo
mode; live failures never switch to fixtures.

Local source preview with the locked Node/pnpm toolchain:

```sh
cd frontend
pnpm install --frozen-lockfile
NUXT_CONTROL_PLANE=true NUXT_APP_BASE_URL=/ \
  pnpm dev --host 0.0.0.0 --port 3100
```

Earlier `overview-*.png` and `workflow-graph.png` show the preserved self-hosted
UI before the DaisyUI SaaS implementation. Stop the source preview with
`docker stop joobqui-console-preview`.

## Tenant operations and self-hosted comparison

- [Tenant Jobs with JSON inspection](tenant-operations-jobs.png)
- [Tenant Queues](tenant-operations-queues.png)
- [Separate self-hosted overview](overview-dark.png)

The tenant captures use a real PostgreSQL-authenticated Viewer session and TLS
Redis with isolated fixture data. They do not show customer production data.
Hosted customers use this tenant UI. The licensed self-hosted entrypoint now requires shared SaaS login and paid
Stripe eligibility. Earlier self-hosted screenshots show the preserved original
navigation in explicit mock mode, not evidence of live license activation.
See [tenant operations](../tenant-operations.md) for controls and limitations.

## Eight completed tenant pages

These captures show the current production SPA in **explicit demo mode**, with
synthetic metadata and disabled mutation controls. They are UI previews, not
payment activation evidence or customer production data.

- [Worker builds](tenant-workflow-builds.png)
- [Workflow archive](tenant-workflow-archive.png)
- [Workflow schedules](tenant-workflow-schedules.png)
- [Alerts](tenant-alerts.png)
- [Access](tenant-access.png)
- [Audit](tenant-audit.png)
- [Security](tenant-security.png)
- [Settings](tenant-settings.png)

Every original navigation destination is now clickable. The active item scrolls
into view on shorter screens. The archive and workflow-engine views have explicit
read-only boundaries documented in the [tenant operations guide](../tenant-operations.md).

## Azu-branded shell and dashboard

Captured from the production SPA in explicit demo mode. The theme follows the
owner's Azu docs screenshot and [extracted palette](azu-extracted-palette.css):
charcoal selection pills, periwinkle links, indigo actions, neutral near-black
surfaces and cyan/violet decorative accents. See the
[theme mapping](../enterprise-ui-review.md#azu-branding-pass--shell-and-dashboard-only).

- [Dark shell and dashboard](azu-shell-dark.png)
- [Light shell and dashboard](azu-shell-light.png)
- [Mobile dashboard](azu-shell-mobile.png)
- [Command palette](azu-command-palette.png)

The code changes stop at the shell/dashboard. Existing data-grid and workflow DAG
components remain available for the next design phase.


## Enterprise HUD bento dashboard

The current local preview uses the viewport-fitted HUD shell/dashboard. All
captures below come from the production SPA in explicit demo mode, retaining the
Azu screenshot/palette theme. Earlier images document previous layout milestones.

- [Desktop HUD — dark](hud-dashboard-dark.png)
- [Desktop HUD — light](hud-dashboard-light.png)
- [1280×720 compact HUD](hud-dashboard-compact.png)
- [Spotlight refresh command](hud-spotlight.png)
- [Mobile document-flow fallback](hud-dashboard-mobile.png)

At desktop sizes >=1024×720, the page fits the viewport and fleet records scroll
inside their tile. Smaller/shorter windows retain document scrolling for
readability. Live queue/job optimistic actions and the new DAG design await the
next phase. See [implementation and validation](../enterprise-ui-review.md#enterprise-hud-and-viewport-fitted-bento-dashboard).

## Modern grid and workflow explorer

The grid/DAG design phase follows the HUD milestone above. Captures below use the
production SPA with its visible **DEMO MODE** banner; mutations are disabled in demo.

- [Jobs with expanded JSON](modern-jobs-dark.png)
- [Hardware-style workflow DAG](modern-workflow-dark.png)
- [Workflow DAG — light](modern-workflow-light.png)
- [Mobile jobs grid](modern-jobs-mobile.png)

The graph is a deterministic demo definition. Live workflow execution/history
remains available separately; live metadata does not yet provide DAG definitions.
See [behavior and validation](../enterprise-ui-review.md#modern-operations-grid-and-dependency-explorer).

Live workflow support was added after these demo captures. Customer workers can
now publish exact-definition dependency observations; the explorer displays their
status and timestamps alongside paged Redis history. Missing publication remains
explicit. See [worker integration](../tenant-operations.md#live-dependency-observations-worker-publisher-v1).
