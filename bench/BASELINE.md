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


# SDK gateway throughput (`script/sdk-gateway-bench`)

Measured on the branch of PR #36 (gateway as merged there, no tuning), server built with `--release`, Crystal 1.22.2,
`CRYSTAL_WORKERS=4`, development settings with `JOOBQUI_LICENSE_DEV_BYPASS` (as `script/sdk-conformance` boots it), local
Redis 7 and PostgreSQL 16. **One shared 4-core machine with 16 GB** ran everything at once: the server instances,
Redis, PostgreSQL, the producer threads and the workers. Treat the numbers as indicative (orders of magnitude, how they
move with workers and instances), not as what a production deployment does. Reproduce with:

```bash
JOOBQ_ENV=test REDIS_HOST=localhost REDIS_PORT=6391 DATABASE_URL=postgres://.../joobqui_bench \
  JOOBQUI_BIN=bin/joobqui-selfhosted script/sdk-gateway-bench --jobs 3000 --rate 100 --seconds 10 --repeats 3
```

It uses a throwaway Redis and an empty database. Each cell is the median of 3 runs (min-max in brackets). A job is a
no-op (`bench/sdk-gateway/<lang>/`); each worker process runs 8 tasks at once (the Python and Go SDKs default to 4;
set to 8 here; the Crystal queue has 8 fibers).

- **drain jobs/s**: 3000 jobs enqueued first, then the workers start; completions per second from the first to the last
  `job.completed` event (JoobQ's event stream, written by the gateway and by the Crystal worker alike).
- **enqueue/s**: how fast 8 producer threads enqueued those 3000 jobs (`POST /api/v1/sdk/jobs`, round robin over the
  instances, each call audited; Crystal: `JoobQ.add` straight to Redis).
- **p50 / p99 ms**: with the workers running, 100 jobs/s for 10 s; from just before each enqueue call to its
  `job.completed` event.

| worker | worker processes | server instances | drain jobs/s | enqueue/s | p50 ms | p99 ms |
|---|---:|---:|---:|---:|---:|---:|
| python | 1 | 1 | 165 (154-168) | 2797 (2385-3030) | 28 (27-30) | 54 (53-141) |
| python | 2 | 1 | 341 (309-351) | 2968 (2448-3491) | 27 (27-27) | 55 (53-56) |
| python | 4 | 1 | 705 (642-860) | 3069 (2993-3297) | 26 (23-27) | 53 (53-53) |
| go | 1 | 1 | 2281 (2150-2281) | 3211 (2658-3530) | 26 (26-27) | 53 (53-53) |
| go | 2 | 1 | 2603 (2594-2687) | 3419 (3072-3460) | 27 (27-28) | 53 (53-53) |
| go | 4 | 1 | 2497 (2255-2923) | 3051 (383-4351) | 27 (27-27) | 53 (53-54) |
| crystal | 1 | none (Redis) | 6534 (6248-7073) | 18485 (18304-30454) | 41 (40-41) | 91 (91-92) |
| crystal | 2 | none (Redis) | 10306 (9898-10341) | 19561 (16941-56863) | 40 (40-41) | 90 (90-90) |
| crystal | 4 | none (Redis) | 14995 (14488-15379) | 18710 (17582-19062) | 40 (40-41) | 89 (89-89) |
| python | 1 | 2 | 163 (162-207) | 3094 (2900-3191) | 28 (27-28) | 53 (52-53) |
| python | 2 | 2 | 351 (325-363) | 3000 (2339-3290) | 27 (27-28) | 52 (52-53) |
| python | 4 | 2 | 684 (655-691) | 2760 (2232-3149) | 26 (23-26) | 52 (52-52) |
| go | 1 | 2 | 2147 (2061-2167) | 3191 (3170-3491) | 27 (27-30) | 52 (52-53) |
| go | 2 | 2 | 2181 (2170-2961) | 2742 (2412-3382) | 27 (26-27) | 53 (52-53) |
| go | 4 | 2 | 3114 (2873-3332) | 3275 (3095-3374) | 26 (26-27) | 52 (51-52) |

## What it shows

- **Latency through the gateway is 26-28 ms at p50 and 52-55 ms at p99**, whatever the language, the number of workers
  or instances. It comes from the long-poll: while the server holds a worker's poll it looks at Redis every 50 ms
  (`SdkGateway#poll_tasks`). The Crystal worker's own polling gives it a higher latency here (40 / 90 ms).
- **A Python worker process drains about 165 jobs/s at concurrency 8**, and that scales with processes (340 with 2, 700
  with 4). The ceiling is the SDK's loop, not the server: when all slots are busy it waits 50 ms before it polls again,
  so one process does about concurrency x 20 tasks per second.
- **A Go worker process drains about 2,300 jobs/s**; more Go processes or a second server instance add little (2,500 to
  3,100), because the server, Redis and the workers share the same 4 cores. That ceiling is this machine's.
- **Crystal on Redis drains 6,500 jobs/s per process and 15,000 with 4**: no HTTP hop, no lease bookkeeping.
- **A second instance** neither helps nor hurts on one machine. It is for more CPU (instances on other machines) and
  availability; leases and waits are claimed atomically in Redis, so the instances do not step on each other.
- Enqueueing through the gateway reached about 3,000 jobs/s from 8 threads, Crystal's `JoobQ.add` about 18,000.

Not measured: TLS, a load balancer, workers on other machines, workflows (one task per run plus a heartbeat per step).
