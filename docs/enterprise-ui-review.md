# Enterprise UI review — Shell and Dashboard

This milestone updates only the SaaS shell and fleet dashboard. It retains the
existing Nuxt 4 / Vue 3 / Tailwind 4 / DaisyUI stack and tenant-safe API contracts.
The subsequent tenant operations milestone is now implemented; see [tenant operations](tenant-operations.md) for its pages, controls and remaining workflow limits.

## Implementation

- `frontend/console/components/ConsoleShell.vue`: prop/event-only shell, compact
  workspace/environment selectors, collapsible icon navigation, sticky frosted
  header, environment observation pill and account menu.
- `ConsoleCommandPalette.vue`: native modal dialog, filtered command list and
  accessible combobox/listbox rendering. Its state, shortcuts, focus and actions
  live in `composables/useConsoleShell.ts`.
- `FleetDashboard.vue`, `FleetMetricCard.vue`, `MetricSparkline.vue`: pure
  presenters with fixed geometry, aligned monospace counters, native semantic
  DaisyUI colors and SVG history plots. Retry counters use warning; nonempty DLQ
  uses error; completions use success.
- `ConsoleShellSkeleton.vue`: uses the dashboard presenter in loading mode so
  metric/chart/table dimensions match the resolved layout. Empty/error states
  contain illustrations, clear copy and appropriate recovery actions.
- `useFleetTelemetry.ts` owns bounded sample history, polling and cancellation;
  presenters never request data. Live failures never switch to demo fixtures.

## Navigation boundary

All **24 existing route files** remain in `frontend/pages`. They include Jobs,
Queues, DLQ, Workers, Alerts, Schedules, Audit, Access, Settings and other workflow
views. Those pages belong to the preserved self-hosted console and use legacy
`/api/v1` endpoints. The SaaS console now has Fleet, Jobs, Queues, DLQ, Workers, Workflows,
Schedules and admin-only Connect. These use tenant-safe APIs; remaining legacy
features are not automatically enabled in SaaS.
No legacy page was removed for this milestone.

## Validation

- SaaS type checking and static production generation passed.
- All 298 frontend unit tests passed.
- All five persisted browser scenarios passed, including scope-switch isolation,
  keyboard palette navigation, collapsed-sidebar focus, account-menu dismissal,
  and exact metric/table geometry before and after loading.
- Automated WCAG checks on dark/light dashboards, command palette and mobile
  returned zero violations; browser page errors: zero.

Preview the source on workspace port **3100**, route `/?demo=1`.

- [Dark dashboard](previews/enterprise-shell-dark.png)
- [Light dashboard](previews/enterprise-shell-light.png)
- [Command palette](previews/enterprise-command.png)
- [Mobile](previews/enterprise-shell-mobile.png)

All screenshots show explicitly marked synthetic demo data. The earlier released
local Phase 4 image on port 4000 is retained separately while this visual pass is
reviewed.

## Azu branding pass — shell and dashboard only

The owner-provided Azu documentation screenshot supplies the visual hierarchy;
the [Colorize palette extraction](previews/azu-extracted-palette.css) supplies the
brand and semantic colors. The screenshot resolves the earlier palette-only
interpretation: active navigation is a flat charcoal pill with periwinkle text,
not a cyan outline. Solid actions are deep indigo; cyan and violet belong in the
faceted brand mark and restrained ambient artwork.

| Role | Light | Dark |
|---|---|---|
| Primary links/charts | `#4a5cc6` | 40% `#4a5cc6` + 60% `#9fb3fe` (approximately `#7d90e8`) |
| Action background / text | `#1e2283` / white | `#1e2283` / white |
| Selected navigation | `#e9ebf8` | `#292b34` |
| Secondary | `#7c3aed` | `#a78bfa` |
| Decorative accent | `#007c7c` | `#22d3ee` |
| Surface / canvas | white / `#ededed` | `#09090a` / `#020308` |
| Sidebar | white | `#050506` |
| Muted text | `#4c505a` | `#a0a0a0` |
| Success | `#064b34` | `#8fc990` |
| Warning | `#7d6700` | `#c7b77c` |
| Error | `#c01d27` | `#fb9890` |

Neutral selection, border and chart surfaces are screenshot-guided application
values; the periwinkle is derived from extracted royal/lightsteel blues. Its
contrast on the dark selection pill is approximately 4.72:1, appropriate for the
console's small navigation labels. Light muted text uses the darker extracted
`#4c505a` because `#666666` failed contrast on a hovered workflow control. The
original extraction is preserved without silently discarding duplicate names.
These mappings reproduce the screenshot's visual roles, not a claim that the
hosted site's complete computed CSS was downloaded.

Inter Variable and JetBrains Mono Variable stay locally bundled with system
fallbacks. The 64px frosted header, neutral outlined search with separate Cmd/K
keycaps, bold group labels and quiet borders follow the reference. All original
navigation destinations and account/environment actions remain available. A
faceted cyan/violet SVG mark references the supplied Azu identity while retaining
the JoobQUI product name. The completion panel carries restrained cyan/violet
ambient gradients; semantic telemetry colors retain their meaning.

Mobile metric cards retain 160px geometry; the desktop HUD uses the viewport tracks
described below. The shell skeleton shares the same
sidebar width/header height and dashboard presenter. Presenters remain prop/event
components; polling, cancellation, scope isolation and API contracts are unchanged.
The work stops at the shell/dashboard. Data-grid and DAG components await the
next design phase; their existing behavior stays available.

See [dark/light/mobile and command palette captures](previews/README.md#azu-branded-shell-and-dashboard).

Validation: frontend type checking and production SPA generation passed. All 16
production-image browser scenarios passed, including dark/light/mobile WCAG
checks, keyboard navigation and skeleton geometry. Four updated captures show
explicit demo data. The locally running image is `joobqui:azu-docs-theme`; doctor
reports valid configuration, reachable PostgreSQL and a current schema.


## Enterprise HUD and viewport-fitted bento dashboard

The current overview uses a 12-column bento grid with 4/4/2/2 metric spans on wide
screens (3/3/3/3 at narrower desktop widths), an 8-column completion chart and
4-column health panel. Main desktop pages fit one viewport at widths >=1024px and
heights >=720px. Metric tracks clamp to 104–148px; chart, health and fleet-table
tracks occupy the remaining fixed viewport budget. The page footer moves out of
the dashboard layout, and the sidebar gets denser controls without removing any
of the original destinations. Other application routes keep normal document flow.

**Zero page scrolling** does not discard records: the fleet table has a bounded,
keyboard-scrollable viewport. Arrow keys and Page Up/Down scroll that panel.
Short/mobile windows and zoomed windows crossing these viewport thresholds use
normal document flow so content and controls remain reachable. Loading, empty and
error views retain the same card and panel geometry. Root-level environment-list
failures merge into the dashboard status strip; retry also reloads environment
access before reading fleet observations.

The Azu palette and screenshot-derived visual roles remain in place. Active links
have a restrained glow, the header and dropdowns use glass surfaces, and the
Spotlight-style command dialog uses a blurred surface with a thin ring instead of
a heavy shadow. CSS hover motion is 200ms. Theme swaps stay atomic to preserve
contrast; reduced-motion preferences are honored. Text enters with translation,
not low-opacity fading, so it stays readable throughout transitions. Empty rows
are separate from the animated data tbody, preventing stale setup copy from
coexisting with arriving records.

`useConsoleActions.ts` provides component-scoped command callbacks, separate from
serialized Nuxt state. The fleet page registers a working **Refresh fleet
telemetry** command; disposal removes it when navigating away. The existing
Cmd/Ctrl+K, arrow/Enter/Escape palette behavior and environment navigation remain.
The shell and dashboard presenters own only props, events and local rendering
interactions. Queue/job optimistic mutations, job-grid keyboard selection and the
new DAG design belong to the next requested design phase.

Validation passed: frontend type checking, production generation/image build,
298 frontend tests and all 21 production-image browser scenarios. New checks cover
1024×768, 1280×720, 1440×900 and 1920×1080 viewport fit; an unobscured page heading;
identical cold/loading/empty/error geometry; visible recovery controls; real
command refresh and disposal; bounded keyboard scrolling; and short/mobile
fallbacks. Existing dark/light/mobile WCAG checks and scope isolation still pass.
At 1280×720 the captured document height is exactly 720px. The running local image
is `joobqui:azu-hud-preview`; no backend migration was required.

See [HUD previews](previews/README.md#enterprise-hud-bento-dashboard). Captures use
visibly marked demo data. This milestone stops before data-grid and DAG changes.

## Modern operations grid and dependency explorer

The next design phase is implemented. Jobs and queues now use compact sticky-header
presenters with reserved action columns, soft status pills, roving row focus
(Up/Down, Home/End, Page Up/Down), and Enter/Left/Right inspection. Inline actions
appear on hover or keyboard focus; native top-layer menus avoid clipping inside
table scroll regions. Loading, empty, filtered-empty and error states have explicit
recovery controls. The command palette accepts `jobs <term>` and registers only
currently authorized contextual actions. Search filters the fetched page, not the
customer's entire Redis dataset.

`useOperations` owns optimistic pause/resume and DLQ redrive. Definite rejection
rolls back the observation; an ambiguous timeout or dependency failure restores
the last observation and visibly marks the outcome unconfirmed. Polling pauses
until reconciliation. Redrive retries preserve the original idempotency key and
member position/revision even if a subsequent read no longer finds the member.
Scope changes and disposal abort requests and reject late responses. An optimistic
empty DLQ is labeled awaiting confirmation until the server acknowledges it.

Expanded payloads use GitBook-inspired syntax colors, monospace text and a copy
control. JSON is rendered as escaped Vue text, with UTF-8 size limits and cyclic
object handling. Clipboard failure leaves selectable text and an actionable error;
copy feedback and expanded details clear on scope changes.

The read-only Vue Flow explorer has hardware-style cards, semantic indicator
lights, animated Bézier edges, minimap, zoom/fit controls, step inspection and an
arrow-navigable accessible step list. Graph validation bounds nodes, edges and
field sizes and rejects duplicate IDs, dangling dependencies and cycles. Motion
respects reduced-motion preferences. The graph currently uses **explicit,
deterministic demo definitions**. Live workflow execution metadata/history remains
in the execution list; it does not contain a published dependency definition.
Live graph mode therefore states this boundary and offers an explicit demo action.
No live failure substitutes synthetic data.

Validation: frontend type checking, 305 unit tests, SPA generation and OCI build
passed. All 30 production-image browser scenarios passed, including dark/light
accessibility checks, keyboard inspection, top-layer row menus, clipboard failures,
optimistic rollback, lost-response reconciliation, stable redrive retry identity,
late-response isolation, graph validation/interaction and reduced motion. A final
focused grid/DAG run checks the graph-control hover contrast adjustment. The local
preview image is `joobqui:azu-grid-dag-preview`; doctor reports valid configuration,
reachable PostgreSQL and a current schema. This UI change needs no migration.

## Live workflow follow-up

The explorer now has a live execution selector, worker observation timestamps,
stale/error evidence and paged redacted history. `useWorkflows` owns transport,
polling, cancellation and clipboard lifetimes; `WorkflowObservationBar` and
`WorkflowHistory` remain prop/event presenters. Exact-definition customer-side
publication supplies the graph. Missing, expired or refused publication is
explicit; a failed read never substitutes fixtures. The original demo screenshots
remain labeled demo. See the current [worker contract](tenant-operations.md#live-dependency-observations-worker-publisher-v1)
and [release record](release-readiness.md#live-workflow-and-release-candidate-follow-up).
