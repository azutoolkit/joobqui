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
| `NUXT_JOOBQ_UPSTREAM` | Where Nitro proxies `/api/v1` in dev / node-server builds |
| `NUXT_APP_BASE_URL=/ui/` | Base path when joobqui serves the static build |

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
pnpm test:e2e     # Playwright against the built app (mock mode): all pages, flows, mobile, axe
```

Playwright uses its own Chromium (`pnpm exec playwright install chromium` once); set `PLAYWRIGHT_CHROMIUM` to use another one.

## Limits

The live driver is unit tested against recorded shapes, and `script/e2e` (see `docs/e2e.md`) drives the built
console against a real joobqui, Redis, Postgres and workflow worker. That run is manual for now; there is no CI for it yet.
