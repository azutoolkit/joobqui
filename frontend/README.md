# JoobQ Console

Operator console for JoobQ queues and durable workflows: overview telemetry, workflow DAG with
event history and time travel, queues, dead letters and workers. Nuxt 3, Pinia, Tailwind v4,
reka-ui primitives (shadcn-style), Vue Flow, Chart.js.

```bash
pnpm install && pnpm dev     # http://localhost:3000, mock mode: no backend needed
```

![Overview](docs/screenshots/desktop/01-overview.png)

## Modes

| Variable | Meaning |
|---|---|
| `NUXT_PUBLIC_MOCK_MODE=true` (default) | In-browser synthetic backend with realtime events; 3 % of commands fail on purpose to show rollbacks (`NUXT_PUBLIC_MOCK_FAILURE_RATE=0` turns that off) |
| `NUXT_PUBLIC_MOCK_MODE=false` | Talks to joobqui's `/api/v1` (+ WebSocket `/api/v1/stream`) |
| `NUXT_PUBLIC_MOCK_ROLE=admin` | Role of the mock user (`viewer`, `operator`, `admin`); `?role=viewer` on the URL overrides it |
| `NUXT_JOOBQ_UPSTREAM` | Where Nitro proxies `/api/v1` in dev / node-server builds (default `http://localhost:8080`; joobqui itself listens on `PORT`, 4000 unless set) |
| `NUXT_APP_BASE_URL=/ui/` | Base path when joobqui serves the static build |

## Roles

The session carries a role: `viewer` reads, `operator` also changes queues, dead letters and workflows, `admin` also manages users.
The signed-in role shows as a badge in the header (`useRole()` gives `role`, `canOperate`, `isAdmin`). Controls that change state are
disabled for viewers with the title "Needs the operator role", including the matching ⌘K commands; the server still enforces it
(`403 forbidden_role` becomes the toast "You need the operator role for that").

## Served by joobqui

joobqui is the console's only host: it serves the static build under `/ui/` and the API under `/api/v1`, same origin.

```bash
NUXT_APP_BASE_URL=/ui/ NUXT_PUBLIC_MOCK_MODE=false pnpm generate     # writes .output/public
JOOBQUI_UI_DIR=frontend/.output/public ./bin/joobqui                 # from the repository root; default dir is public/ui
```

The Dockerfile builds it the same way and copies `.output/public` to `public/ui`. Pages: overview, workflows, queues, dead letters, workers, settings, `/login` and `/signup`. Sign-up calls `POST /api/v1/accounts` (`accounts.create` in the drivers). Whether it is offered comes from `sign_up` in `GET /capabilities` (`open`, `invite` or `closed`, set on the server by `JOOBQUI_SIGNUP`): the sign-in page shows its sign-up link for `open` and `invite`, and the sign-up page shows its form (with an invite-code field under `invite`) or, when closed, a message that an administrator makes accounts. In mock mode `sign_up` is `open`, and sign-up, like sign-in, accepts anything. The server limits sign-up attempts to 10 per client per 10 minutes; behind a reverse proxy it needs `JOOBQUI_CLIENT_IP_HEADER` (for example `Fly-Client-IP`) to tell clients apart. A 401 from the API sends the user to `/login`.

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
