# Allocation baseline (before the Azu refactor)

Taken on commit `b3809a1` (the legacy `/api/v1` stack, HEAD with the workflow files restored), Crystal 1.22.2,
`--release`, `CRYSTAL_WORKERS=1`, local Redis and PostgreSQL, one in-process handler call per request (no socket).
Reproduce with:

```bash
JOOBQ_ENV=test REDIS_HOST=localhost REDIS_PORT=6391 crystal run --release bench/allocations.cr
```

It flushes Redis: use a throwaway one.

| Route | Status | Bytes/request | Net of harness floor | us/request |
|---|---:|---:|---:|---:|
| harness floor (a handler that prints `{"ok":true}`) | 200 | 34,307 | 0 | 16.7 |
| GET /capabilities (public, no Redis) | 200 | 40,689 | 6,382 | 32.4 |
| GET /openapi.json (public, large body) | 200 | 136,438 | 102,131 | 40.3 |
| GET /queues (authenticated, Redis) | 200 | 42,644 | 8,337 | 646.4 |
| GET /nope (authenticated, 404 envelope) | 404 | 39,946 | 5,639 | 51.4 |
| POST /session `{}` (public, 422 envelope) | 422 | 39,683 | 5,376 | 46.9 |
| POST /queues/default/pause (operator write, audited) | 204 | 5,695 | n/a (no body: below the floor) | 242.0 |

## How to read it

- **Compare runs of this file, not absolute numbers.** About 34 KB of every response that has a body is the
  harness itself (`HTTP::Server::Response`, its `IO::Memory`), the same before and after the refactor. The column
  "net of harness floor" is what the application adds on top of it.
- **Bytes are stable, time is not.** Two runs gave 40,688 and 40,689 bytes for `/capabilities`, but 755 and 646 us
  for `/queues` (Redis round trips on a shared machine). Judge allocation changes by bytes; judge time only by large,
  repeated differences.
- `/queues` is dominated by Redis calls (about five per queue, see plan phase P7), not by allocation.
- `/openapi.json` is built once and cached (`ApiDescription#body`); its ~100 KB is the cached text being copied into the
  response buffer, so it is not an optimisation target.
- This does not cover the WebSocket stream, `/metrics` or concurrency; add those to the file when phase P4 / P7
  touches them.
