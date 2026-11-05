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


# SDK gateway throughput after the transport change (PR "SDK gateway throughput")

The same benchmark, the same settings (`--jobs 3000 --rate 100 --seconds 10 --repeats 3`, `CRYSTAL_WORKERS=4`,
server built with `--release`, Crystal 1.22.2, local Redis 7 and PostgreSQL 16), now with TypeScript and Java too.
**Before** is the base commit (`78cfb25`, the gateway and SDKs of #39); **after** is this branch: polls woken by
notifications instead of a 50 ms timer, outcomes and heartbeats batched (`POST /sdk/tasks/ack`,
`POST /sdk/tasks/heartbeat`), every gateway call made beside the handlers, kept-alive connections. Machine: one shared
container, 4 cores (`nproc` 4), 16 GB, running the server instances, Redis, PostgreSQL, the producers and the workers
at once; other jobs shared it during both runs. Each run takes about 65 minutes (27 configurations x 3 repeats). Treat
the numbers as indicative: they show orders of magnitude and directions, not production capacity. With drain rates of
several thousand jobs/s, a 3000-job backlog lasts under a second, so those cells move by 10-20 % between repeats.

Median of 3 runs (min-max for the drain rate); `x` is after / before.

| worker | processes | instances | drain jobs/s before | drain jobs/s after | x | p50 ms before / after | p99 ms before / after | enqueue/s before / after |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| python | 1 | 1 | 158 (157-158) | 2680 (2537-2709) | 17.0 | 28 / 7 | 54 / 8 | 3218 / 3455 |
| python | 2 | 1 | 330 (317-337) | 4260 (4212-4510) | 12.9 | 28 / 7 | 53 / 8 | 3282 / 3295 |
| python | 4 | 1 | 721 (643-1033) | 5234 (5225-5823) | 7.3 | 26 / 7 | 53 / 9 | 3394 / 3515 |
| go | 1 | 1 | 1952 (1768-2291) | 2656 (2597-2741) | 1.4 | 27 / 7 | 53 / 9 | 3941 / 3557 |
| go | 2 | 1 | 2419 (2336-2592) | 4798 (4154-5637) | 2.0 | 27 / 7 | 53 / 9 | 3705 / 3146 |
| go | 4 | 1 | 2805 (2610-2808) | 5595 (5261-5658) | 2.0 | 27 / 7 | 52 / 10 | 3709 / 3882 |
| typescript | 1 | 1 | 1611 (1592-1847) | 1898 (1815-2215) | 1.2 | 28 / 7 | 53 / 13 | 3513 / 3247 |
| typescript | 2 | 1 | 1885 (1463-2305) | 2906 (2813-2914) | 1.5 | 27 / 8 | 54 / 13 | 3683 / 2859 |
| typescript | 4 | 1 | 1879 (1804-2250) | 3114 (2590-4397) | 1.7 | 25 / 7 | 54 / 15 | 3434 / 2524 |
| java | 1 | 1 | 925 (862-1205) | 2099 (1930-2305) | 2.3 | 29 / 7 | 61 / 15 | 3347 / 2970 |
| java | 2 | 1 | 1043 (1012-1147) | 2499 (2409-2690) | 2.4 | 24 / 8 | 56 / 15 | 3473 / 2863 |
| java | 4 | 1 | 1148 (1003-1228) | 3218 (2895-3467) | 2.8 | 21 / 7 | 54 / 14 | 3085 / 3646 |
| crystal | 1 | none (Redis) | 6436 (6171-6463) | 6436 (6436-6664) | 1.0 | 41 / 41 | 91 / 91 | 19592 / 22372 |
| crystal | 2 | none (Redis) | 10201 (10166-10788) | 10523 (10098-10635) | 1.0 | 41 / 41 | 90 / 90 | 18226 / 20384 |
| crystal | 4 | none (Redis) | 14629 (14488-14920) | 14213 (14146-14418) | 1.0 | 41 / 40 | 90 / 90 | 19361 / 20559 |
| python | 1 | 2 | 157 (154-168) | 2695 (2631-2754) | 17.1 | 28 / 7 | 53 / 8 | 3057 / 3327 |
| python | 2 | 2 | 333 (311-358) | 4026 (3749-4236) | 12.1 | 27 / 7 | 53 / 8 | 3237 / 3377 |
| python | 4 | 2 | 714 (680-1068) | 4982 (4982-4998) | 7.0 | 26 / 7 | 52 / 9 | 3303 / 3368 |
| go | 1 | 2 | 2382 (2245-2424) | 2606 (2325-2626) | 1.1 | 27 / 7 | 52 / 8 | 3501 / 3300 |
| go | 2 | 2 | 3332 (3150-3420) | 3925 (3860-3962) | 1.2 | 27 / 6 | 52 / 8 | 3322 / 3410 |
| go | 4 | 2 | 3721 (3583-3905) | 5243 (5118-6274) | 1.4 | 27 / 6 | 52 / 8 | 3426 / 3465 |
| typescript | 1 | 2 | 1752 (1740-1949) | 1862 (1835-1867) | 1.1 | 28 / 7 | 53 / 9 | 3427 / 3265 |
| typescript | 2 | 2 | 2226 (2150-2318) | 3017 (2990-3299) | 1.4 | 27 / 8 | 53 / 10 | 3418 / 3085 |
| typescript | 4 | 2 | 2499 (2267-2516) | 4230 (3977-4297) | 1.7 | 24 / 7 | 52 / 10 | 3323 / 3480 |
| java | 1 | 2 | 1380 (1320-1443) | 2226 (2144-2289) | 1.6 | 28 / 7 | 53 / 9 | 3448 / 3129 |
| java | 2 | 2 | 1374 (1300-1434) | 3144 (3130-3329) | 2.3 | 27 / 8 | 54 / 11 | 3319 / 3411 |
| java | 4 | 2 | 1278 (1190-1289) | 3362 (3256-3931) | 2.6 | 24 / 7 | 53 / 11 | 3340 / 3309 |

## What it shows

- **Latency through the gateway fell from 26-29 ms to 6-8 ms at p50, and from 52-61 ms to 8-16 ms at p99**: the poll
  answers when the job arrives instead of on the next 50 ms tick. The p50 that is left is mostly the 5 ms the acker
  waits to batch outcomes (`ack_linger`) plus the enqueue call and the event stream.
- **Python went from 158 to about 2,700 jobs/s per process (17x)**, 5,000 with 4 processes: its worker no longer sleeps
  50 ms when its slots are full, and a no-op handler hands its outcome to the acker instead of waiting for an HTTP call.
- **Go doubles with 2 or 4 processes (2,400-2,800 to 4,800-5,600)**, Java gains 2-3x, TypeScript 1.2-1.7x. One process
  of each now does 1,900-2,700 jobs/s; past about 5,000-5,600 jobs/s in total the server instance, Redis and the
  workers are out of CPU on this machine (a second instance on the same 4 cores helps little).
- **Crystal (direct Redis) is unchanged**, 6,400 per process and about 14,500 with 4: it is the reference, not affected.
- **Enqueue through the gateway is unchanged (about 3,000-3,500/s from 8 producer threads)**: each call is still one
  audited HTTP request. `POST /sdk/jobs/batch` (`enqueue_many`) stores up to 500 jobs per call; the benchmark does not
  use it.

## Direct Redis: what it would take

Per process the gateway SDKs now reach 30-40 % of a Crystal worker on Redis (2,000-2,700 vs 6,400 jobs/s), and with 4
processes about 35-40 % (5,200-5,600 vs 14,200), on a machine where the gateway's own CPU comes out of the same 4 cores.
The remaining gap is the server's work per task (lease record, sorted sets, stats, event, two HTTP calls amortised over
batches), not a timer any more. A direct path would remove the HTTP hop and the lease bookkeeping, at most the 2.5-3x
measured here, and only if the SDKs reimplemented what the gateway enforces. It would mean:

1. JoobQ's job steps (claim with pause and concurrency checks, complete, fail to retry or dead letter, lease renewal and
   expiry) moved into versioned Lua scripts in azutoolkit/joobq, so all 8 SDKs and Crystal run the same code;
2. the server loading them and handing a worker, at registration, their SHAs and a scoped Redis ACL user (keys of its
   queues only);
3. the gateway keeping registration and the token, workflows, sealed jobs (the keys never leave the server), the
   sweeper and delayed promotion.

Recommendation: do not build it yet. First measure the gateway with its instances on their own machines (here they
share 4 cores with everything), and use `enqueue_many` for producers; revisit direct Redis if a deployment needs more
than one gateway instance per few thousand jobs/s.
