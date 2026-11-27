# JoobQ Console

Operator console for JoobQ queues and durable workflows: overview telemetry, workflow DAG with
event history and time travel (and bulk actions on runs), queues, jobs, dead letters, workers, schedules, alerts and
notification channels, and, for admins, access (accounts and API tokens) and the audit log; every account has a Security page
for two-factor authentication. Nuxt 4, Pinia, Tailwind v4, reka-ui primitives (shadcn-style), Vue Flow, Chart.js.

```bash
pnpm install && pnpm dev     # http://localhost:3000, mock mode: no backend needed
```

![Overview](../docs/site/public/screenshots/overview-dark.webp)

## Modes

| Variable | Meaning |
|---|---|
| `NUXT_PUBLIC_MOCK_MODE=true` (default) | In-browser synthetic backend with realtime events; 3 % of commands fail on purpose to show rollbacks (`NUXT_PUBLIC_MOCK_FAILURE_RATE=0` turns that off) |
| `NUXT_PUBLIC_MOCK_MODE=false` | Talks to joobqui's `/api/v1` (+ WebSocket `/api/v1/stream`) |
| `NUXT_PUBLIC_MOCK_ROLE=admin` | Role of the mock user (`viewer`, `operator`, `admin`); `?role=viewer` on the URL overrides it |
| `?without=workflow_updates,workflow_schedules` (mock mode, on the first page load) | Reports those capability flags as false, to see the console without them; any of `search_attributes`, `workflow_schedules`, `workflow_versioning`, `continue_as_new`, `workflow_updates`, `workflow_replay`, `workflow_retention`, `workflow_build_ids`, `workflow_scopes`, `workflow_archive` |
| `?definitions=2000` (mock mode, on the first page load) | Adds that many made-up registered workflows (at most 20,000) to the mock's, to try the Workflows page's list with thousands of names; starting one of them is not simulated |
| `?scheduler=down` (mock mode, on the first page load) | The mock has no process that fires workflow schedules, so the schedules page shows its warning |
| `NUXT_JOOBQ_UPSTREAM` | Where Nitro proxies `/api/v1` in dev / node-server builds (default `http://localhost:8080`; joobqui itself listens on `PORT`, 4000 unless set) |
| `NUXT_APP_BASE_URL=/ui/` | Base path when joobqui serves the static build |

## Roles

The session carries a role: `viewer` reads, `operator` also changes queues, jobs, dead letters, workflows, schedules and alert rules, `admin` also manages accounts, API tokens and notification channels and reads the audit log.
The signed-in role shows as a badge in the header (`useRole()` gives `role`, `canOperate`, `isAdmin`). Controls that change state are
disabled for viewers with the title "Needs the operator role", including the matching ⌘K commands; the Access and Audit pages (and the
Channels tab of Alerts) are listed and usable for admins only, and say so to anyone else. The server enforces every role either way
(`403 forbidden_role` becomes the toast "You need the operator role for that").

## Served by joobqui

joobqui is the console's only host: it serves the static build under `/ui/` and the API under `/api/v1`, same origin.

```bash
NUXT_APP_BASE_URL=/ui/ NUXT_PUBLIC_MOCK_MODE=false pnpm generate     # writes .output/public
JOOBQUI_UI_DIR=frontend/.output/public ./bin/joobqui                 # from the repository root; default dir is public/ui
```

The Dockerfile builds it the same way and copies `.output/public` to `public/ui`.

## Pages

| Page | Route | Role | Notes |
|---|---|---|---|
| Overview | `/` | viewer | KPIs, throughput and latency charts, per queue or all |
| Workflows, a run | `/workflows`, `/workflows/:id` | viewer; operator to act; admin to register an attribute name or force a migration | Filters (status, id or name, and search attributes: equals, starts with, between, kept in the URL as `eq`, `prefix` and `range`), run graph, event history with time travel. A checkbox column and a bulk bar (terminate, cancel, signal, re-drive up to 200 runs, with a dry run). A run shows its worker build pin (and why it waits when no worker of its set is alive; admin can re-pin it), its cancellation scopes (operator can cancel one with a reason; a non-cancellable scope is shielded) and its search attributes (editable while open), its place in a continue-as-new chain ("Run 2 of 3", previous and next run), and Continue as new, Replay, Migrate (always a dry run first) and Send update, plus Updates and Versions tabs. See "Workflow search attributes, schedules and lifecycle" in `docs/api-contract.md` |
| Workflow schedules | `/workflow-schedules` | viewer; operator to pause, resume, trigger, backfill; admin to create, edit, delete | Recurring starts of a workflow (not the job schedules of Schedules). A banner says whether any process is firing them (`GET /workflow-scheduler`): with none, schedules do not fire. Needs `features.workflow_schedules` |
| Worker builds | `/workflow-builds` | viewer; admin to promote, retire or re-pin | The compatibility sets of worker builds: builds, which workflows start on each, open pinned runs, live workers, backlog, and a `Stalled` warning for a set with queued work and no worker (its runs wait). Promote a build as default for a workflow or `*`, retire (with the `409 build_in_use` counts and a force checkbox; force never overrides a workflow's default), and bulk re-pin a set's runs in batches (it asks again only while a batch moved something). The rolling-deploy warning shows before the first promote or re-pin. Needs `features.workflow_build_ids` |
| Workflow archive, an archived run | `/workflow-archive`, `/workflow-archive/:id` | viewer; operator to replay | Runs retention exported before deleting them: a paged list (a damaged file is shown, not linked), the final state without payloads, and the events a page at a time (`$truncated` values read "too large to show"). Replay from archive shows the same result as a live replay; a redacted copy cannot be replayed. The retention note on Workflows carries the archive counts and failures. Needs `features.workflow_archive` (404 means no archive is configured) |
| Queues, a queue | `/queues`, `/queues/:name` | viewer; operator to pause/resume/clear/resize | CSV/JSON export links |
| Jobs, a job | `/jobs`, `/jobs/:jid` | viewer; operator to retry/delete | Tabs by state; payloads shown with secret-looking values masked |
| Dead letters | `/dlq` | viewer; operator to re-drive/purge | Bulk actions, CSV/JSON export links |
| Workers | `/workers` | viewer | |
| Alerts | `/alerts` | viewer; operator for rules and acknowledging; admin for the Channels tab | Alerts, Rules, Channels |
| Schedules | `/schedules` | viewer; operator to pause/resume/run now | Needs `features.schedules`; the schedules are fired by worker processes |
| Access | `/access` | admin | Accounts (role, active, Reset 2FA) and API tokens (create, shown once; revoke) |
| Audit | `/audit` | admin | Filters, CSV/JSON export |
| Security | `/security` | any signed-in account | Two-factor authentication: QR code (drawn in the browser), recovery codes. An account whose role must have it is kept here until it has (`middleware/mfa-enrol.global.ts`) |
| Settings | `/settings` | any; admin for the server's settings | One category at a time, chosen in the tab list on the left (`?tab=<id>`): Licence, Workers, the server's setting groups, Appearance. Only settings the console manages are listed |
| Documentation | outside link | any | Opens `https://www.joobq.io/docs/` (`utils/links.ts`) in a new tab; the console has no documentation pages |
| Sign in, Create account, Forgot password, Reset password, Confirm email | `/login`, `/signup`, `/forgot`, `/reset`, `/verify` | public (`utils/publicPaths.ts`) | Sign-in shows "Sign in with …" when `GET /capabilities` has `sso.enabled`, and a second step for an account with two-factor authentication. Reset and confirmation links carry the token in the URL fragment |

Sign-up calls `POST /api/v1/accounts` (`accounts.create` in the drivers). Whether it is offered comes from `sign_up` in `GET /capabilities` (`open`, `invite` or `closed`, set on the server by `JOOBQUI_SIGNUP`): the sign-in page shows its sign-up link for `open` and `invite`, and the sign-up page shows its form (with an invite-code field under `invite`) or, when closed, a message that an administrator makes accounts. In mock mode `sign_up` is `open`, and sign-up, like sign-in, accepts anything. The server limits sign-up attempts to 10 per client per 10 minutes; behind a reverse proxy it needs `JOOBQUI_CLIENT_IP_HEADER` (for example `Fly-Client-IP`) to tell clients apart. A 401 from the API sends the user to `/login`.

## Architecture

- **Contract first.** `services/api/contract.ts` is everything the UI needs from a backend. `mockDriver`
  implements all of it; `liveDriver` maps it to HTTP. `GET /capabilities` decides which features a page shows;
  unsupported ones render an explanation, never a broken page. See `docs/api-contract.md`.
- **Stores** (`stores/`) hold state and optimistic updates (`utils/optimistic.ts`); they use no Nuxt
  auto-imports, so they are unit tested with plain Vitest.
- **Realtime** (`services/realtime.ts`): one transport, events batched every 100 ms, routed to stores; a
  `stream.gap` refetches whatever is loaded. WebSocket reconnects forever with backoff and resumes from the last event id.
- **Time travel**: the page folds the event history up to the scrubbed position (`utils/derive-state.ts`).
- **SSR**: chrome and skeletons render on the server; data, charts and the graph are client-only.

## Look and feel

The console, the licence portal (`console/`), the website and the docs share one system ("Matte Graphite"): solid
surfaces, 1px borders, a surface step for depth, 6px controls and 8px panels, Inter and JetBrains Mono. Dark is graphite,
light is paper; both themes and the toggle stay.

- The tokens are `assets/css/main.css` (shadcn variables, both themes). The portal's DaisyUI themes in
  `console/assets/main.css` repeat the values, and `console/assets/operations.css` maps the shadcn names onto them.
  The website holds the dark values in `../website/src/styles/global.css` and a hand-made copy for its console replica
  in `../website/src/styles/console-replica.css`: change a value in all of them.
- No gradients, glows, blur or drop shadows (focus rings stay). Radii above `rounded-lg` are capped at the panel radius.
- Nothing moves but what reports loading: spinners and skeleton placeholders. Colours change in 150 ms, and dialogs,
  sheets, menus and toasts fade in and out in at most 150 ms without zooming or sliding; charts, counters, timeline
  bars and graph edges are drawn in place.
- Under `prefers-reduced-motion: reduce` nothing transitions, fades or pulses, and scrolling is not smoothed. A
  spinner keeps turning: in a button or a panel it is the only sign that work is in progress. A spin that is
  decoration (the "running" status mark) opts out with `motion-reduce:animate-none`.
- Every control answers the pointer with a colour step and never moves or resizes; keyboard focus is the accent ring.
  In the portal a button without a colour class is the console's outline button (a control border, the hover surface):
  DaisyUI's own neutral button has no edge on a card and loses its outline on hover.
- No page scrolls sideways at 360 px. A wide table sits in an `overflow-x-auto` wrapper, a row of badges wraps, and a
  field beside a button may shrink (`min-w-0 flex-1`). The e2e suites check every page of both products at that width.
- A box that scrolls must be reachable with the keyboard. `ScrollRegion` (`components/common`) is the wrapper: while
  its content overflows it takes focus and has a name, and while everything fits it adds no tab stop. The `Table`
  primitive uses it; a command in a `<pre>` that may scroll carries `tabindex="0"`, `role="region"` and a label. The
  suites run axe at 360 px too, where a block that fits a desktop becomes a scrolling one.
- A secret the portal shows once (a Pro key, an enrollment token, a client secret, recovery codes) is a
  `.console-secret` block: the whole value, wrapped, with a copy button under it. A one-line field hides most of a key.
- Orange (`primary`) is the brand: the primary action, the 2px edge of the current nav item, focus rings, checked
  controls, and the border and tint of the default badge and of a pressed filter (`Button` variant `selected`). It is
  never a data mark: sparklines and meters are neutral, chart series use the state colours.
- State has its own colours and never borrows the brand's: `success`, `warning` (waiting, retrying, compensating),
  `danger`, `active` (running: the same blue in the graph, the timeline and the Steps view) and `compensated`.
- Orange text is only safe on the canvas, a card or the muted step. On a tint or a hover surface use `text-foreground`
  and keep the orange as the border: the e2e suite runs axe colour contrast in both themes and fails otherwise.
- In the portal, DaisyUI's state badges and alerts are restyled in `console/assets/main.css` as the console's outlined
  tints (state-coloured edge, 10 % fill), and its buttons, badges and alerts carry no background image, so axe can
  measure their contrast.
- `tests/design-guardrails.test.ts` fails, with file and line, on what a search can find in the sources of both
  products: a raw Tailwind palette colour, a gradient, blur, a shadow, a radius above the panel's, a decorative
  animation, an overlay that zooms or slides, and the colours of the previous brand.
- `components/common/JoobQBrandMark.vue` is the mark; the favicon in `nuxt.config.ts`, the website and the docs draw
  the same one.
- After a visible change, regenerate the docs' console screenshots (`../docs/scripts/screenshots.mjs`, mock mode); the
  website's frames show the same files.

## Scripts

```bash
pnpm test         # Vitest: utils, simulation, stores
pnpm typecheck    # vue-tsc (needs `nuxt prepare` once)
pnpm build        # node-server build;  pnpm generate for static output
pnpm test:e2e     # Playwright against the built app (mock mode; run `pnpm build` first): all pages, flows, mobile, axe
```

Playwright uses its own Chromium (`pnpm exec playwright install chromium` once); set `PLAYWRIGHT_CHROMIUM` to use another one.

## Limits

The live driver is unit tested against recorded shapes, and `script/e2e` (see `docs/e2e.md`) drives the built
console against a real joobqui, Redis, Postgres and workflow worker. CI runs it as the "real stack" job (`.github/workflows/ci.yml`) when the `JOOBQ_PRO_TOKEN` secret is available.
