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
