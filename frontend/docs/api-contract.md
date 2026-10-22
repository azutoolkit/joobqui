# Console ⇄ server contract (`/api/v1`)

Same origin; session cookie or `Authorization: Bearer`. Mutations need `X-Requested-With: joobqui`.
Errors: `{ "error": { "code", "message", "details", "request_id" } }`; `401` means sign in. Lists:
`{ "items": [...], "next_cursor": string|null }`, `limit ≤ 200`.

| Method & path | Purpose |
|---|---|
| `GET /capabilities` | `api_version`, `versions`, `features{…}`, `limits` |
| `GET/POST/DELETE /session` | current user / login `{user,password}` / logout |
| `GET /workflows` `?status&name&search&cursor&limit` | list; `name` is exact, `search` is a case-insensitive substring of id or name |
| `POST /workflows` `{name,input?,id?}` | start |
| `GET /workflows/:id` · `GET /workflows/:id/history?after_seq` | detail (with steps) · events |
| `POST /workflows/:id/signal` `{name,payload?}` · `…/query` `{name}` | signal · read-only query |
| `POST /workflows/:id/terminate` · `…/cancel` `{reason?}` | end now · cancel with compensation |
| `POST /workflows/:id/steps/:step/retry` | re-run a failed activity step |
| `POST /workflows/:id/redrive` | start a new run with the same name and input as a failed/terminated/cancelled/timed-out one; returns the new run (`409` otherwise) |
| `GET /queues` · `POST /queues/:n/pause\|resume\|clear` · `PUT /queues/:n/concurrency` `{concurrency}` | queues |
| `GET /dlq` `?queue&cursor&limit` · `POST /dlq/redrive` `{jids}` · `POST /dlq/purge` `{jids}\|{queue,all:true}` | dead letters; bulk calls return `{succeeded,missing,unredrivable,conflicted}` |
| `GET /workers` | registered worker nodes |
| `GET /telemetry/summary?window=1m\|15m\|1h\|24h\|7d` | KPIs + series |
| `GET /stream` (WebSocket, `?since=<id>`) | envelope `{v:1,id,ts,type,data}`; types in `types/events.ts` |

Types for every payload live in `types/`; the mock driver is the executable reference.
