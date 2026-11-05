---
description: >-
  Where your job and workflow code runs, how SDK workers reach JoobQUI, what
  at-least-once delivery and checkpoints mean for your handlers, and why the
  SDKs talk to the gateway instead of Redis.
icon: gears
layout:
  title:
    visible: true
  description:
    visible: true
  tableOfContents:
    visible: true
  outline:
    visible: true
  pagination:
    visible: true
---

# How Workers Run Your Code

A worker is a process **you** build and run, in your own codebase, with your own dependencies. JoobQUI never receives, stores or runs your code. This page explains what that means for the code you write and for how you deploy it.

---

## Your code stays in your process

You register handlers by name: a job with `@job("name")` / `defineJob(...)` / `JobDef::new(...)`, a workflow with `workflow("name")`. When a task arrives, the worker looks the name up and calls your function **in its own process**, so a handler can use everything your application has:

- `ctx.app` is the container you built the worker with (database pools, HTTP clients, configuration): `JoobQWorker(..., app_context=app)` in Python, `new JoobQWorker({ ..., app })` in TypeScript, `joobq.NewWorker(client, id, queues, app)` in Go, and so on (the table is in `templates/sdks/CONTRACT.md`).
- `ctx.context` is the request context the producer attached (`tenant_id`, `request_id`, `traceparent`, ...). Jobs and workflows a handler starts through `ctx` carry it on.

What JoobQUI holds is data about the work, never the work itself: the job or workflow **name**, its **JSON payload**, the **checkpoints** (each finished workflow node's output), the attempt count and, on failure, the error class, message and stack frames.

```mermaid
flowchart LR
    subgraph Yours["Your infrastructure"]
        App["Your app (producer)"]
        W1["Worker process 1 · your code"]
        W2["Worker process 2 · your code"]
    end
    subgraph JQ["JoobQUI (self-hosted)"]
        GW["SDK gateway · /api/v1/sdk"]
        UI["Console & API · /ui, /api/v1"]
    end
    Redis[("Your Redis · queues, runs")]
    PG[("PostgreSQL · accounts, audit")]
    App -- "HTTPS: enqueue / start" --> GW
    W1 -- "HTTPS long-poll, heartbeat, complete" --> GW
    W2 -- "HTTPS long-poll, heartbeat, complete" --> GW
    GW --> Redis
    UI --> Redis
    UI --> PG
```

---

## Outbound HTTPS only

An SDK worker opens every connection itself. It never listens on a port, so it runs behind NAT, in a private subnet or on a laptop without any inbound rule:

1. **Register** its workflows' blueprints (`POST /api/v1/sdk/blueprints`: each workflow's nodes, references and queries, versioned by content hash; see below), then itself (`POST /api/v1/sdk/workers/register`) with its language, queues, concurrency, service and team, and again every 10 seconds: that is its heartbeat on the console's **Workers** page.
2. **Long-poll** (`POST /api/v1/sdk/tasks/poll`, `timeout_ms` 5000) for its free slots plus a few more (`prefetch`). The server holds the request until a task is there, and answers the moment one arrives (every server instance is told), or until 5 seconds pass.
3. **Run** up to `concurrency` tasks at once. All of a worker's leases are renewed together (`POST /api/v1/sdk/tasks/heartbeat`) every third of their lifetime (30 seconds by default).
4. **Report** the outcomes in batches (`POST /api/v1/sdk/tasks/ack`, up to 100 per call; a failure carries its stack trace). A task stays leased until its outcome is acknowledged.

Your handlers never wait for these calls: they run on threads, goroutines or tasks of the worker's own (in PHP, in the pool's parent process), so a slow network slows the reports, not your code.

Every call carries `Authorization: Bearer $JOOBQUI_SDK_TOKEN`. While the server cannot be reached or answers 5xx, the worker waits 250 ms, doubling up to 5 s, and tries again: restarting or upgrading JoobQUI pauses workers, it does not crash them.

---

## At-least-once delivery: make handlers idempotent

A task is leased to one worker at a time. If that worker stops renewing the lease (it crashed, was killed, lost the network for longer than the lease), the gateway gives the task to another worker with `attempt + 1`, using one retry; a job with no retry left goes to the dead letter queue as `LeaseExpired`.

So a handler **can run more than once** for the same job: once on the worker that died after doing the work but before reporting it, once on the next one. Write handlers so that running them twice is harmless: use the job's id (on the leased task, `ctx.task`) or a business key as an idempotency key with your payment provider, upsert instead of insert, check before you send the email.

A worker that receives SIGTERM or SIGINT stops polling, lets its running tasks finish (30 seconds by default) and deregisters, so deploys and scale-downs do not cause duplicate runs. The SDKs run `concurrency` tasks concurrently; PHP, which has no threads, forks a pool of `concurrency` processes (with ext-pcntl and ext-posix; without them it runs one task at a time) that share no state, so each gets its own app (`appFactory`).

---

## Workflows resume from checkpoints, by node name

An SDK workflow runs as one task inside a worker. After each node finishes, the worker sends that node's output to JoobQUI as a **checkpoint**, keyed by the node's name. When another worker takes the run over, it skips every node whose name has a checkpoint and continues with the rest.

That makes the **names and order of the nodes part of a run's state**:

- **Renaming** a step while runs are open makes the renamed step run again in those runs (its old checkpoint no longer matches).
- **Removing or reordering** steps can leave an open run with checkpoints that do not fit the new blueprint: a later step's `output("old-step")` reference has nothing to read.
- **Adding** a step at the end is safe; the open runs run it when they get there.

To change a workflow's shape while runs are in flight, deploy it under a **new workflow name** (`order-checkout-v2`), start new runs on it, and keep the old definition registered until its runs have finished. Crystal workflows on joobq-pro can use worker **build ids** instead, which pin each run to the build that started it: see [Worker Builds](../how-to/zero-downtime-worker-builds.md). The SDKs have no build ids.

The console shows an SDK run with the structure of the blueprint its worker registered for the version the run started on, also the steps that have not run, and `POST /api/v1/workflows/:id/query` answers the blueprint's queries on the server from the run's input and checkpoints, without asking a worker. A new blueprint is a new version beside the old ones; runs in flight keep theirs.

Durable waits (`wait_for`, `timer`) hold no lease: the worker hands the run back to the gateway, which queues it again when the signal arrives or the timer is due.

---

## Payloads and outputs are JSON

Job payloads, workflow inputs, step outputs and signal payloads travel as JSON and are stored in Redis as JSON. Pass identifiers and plain values (strings, numbers, booleans, lists, objects), not objects with behaviour, open connections or file handles: load those in the handler from `ctx.app`. Large binary data belongs in your own storage, with its key in the payload.

Fields listed as sealed (`encrypted_fields`, `encryptedFields`, ...) are encrypted by the gateway with the server's `JOOBQUI_PAYLOAD_KEYS` before they are stored and opened when the task is leased: your handler sees plain values, Redis never does (see [Payload Encryption](../how-to/seal-sensitive-job-payloads.md)).

---

## One shared SDK token

Every SDK worker and producer of a deployment uses the same bearer token, the server's `JOOBQUI_SDK_TOKEN`. There are no per-worker tokens. The token:

- works only on `/api/v1/sdk/*` and acts with the **operator** role there: it can enqueue jobs, start and signal workflows, and lease and report tasks on any queue;
- cannot sign in to the console, read the audit log or manage users and tokens;
- is compared in constant time; in production the server refuses to start with one shorter than 32 characters.

Treat it like a database password: keep it in a secret store, give it only to your workers and producers, and rotate it by changing it on the server and restarting the workers with the new value.

---

## Workers keep running when a licence lapses

The SDK gateway is checked before the licence. If a self-hosted licence expires or is disabled, the console and `/api/v1` answer `402 paid_license_required` until it is renewed, but `/api/v1/sdk/*` keeps serving: **your workers and producers go on running jobs and workflows**. Your production traffic never depends on the licence server being reachable.

---

## Crystal workers and gateway workers

| | Crystal (JoobQ, JoobQ Pro) | Python, TypeScript, Ruby, Go, Rust, Java, PHP, .NET |
|---|---|---|
| Talks to | Your Redis directly | The JoobQUI SDK gateway, over HTTPS |
| Needs | `REDIS_URL` (or `REDIS_HOST`/`REDIS_PORT`/`REDIS_PASS`) and, for sealed fields, the same `JOOBQUI_PAYLOAD_KEYS` as the server | `JOOBQ_GATEWAY_URL` and `JOOBQUI_SDK_TOKEN` |
| Seals fields | In the worker (`encrypted_property`) | In the gateway (`JOOBQUI_PAYLOAD_KEYS` on the server) |
| Workflows | The joobq-pro engine, with build ids | In the worker, checkpointed through the gateway |
| Speed | Fastest: no HTTP hop | HTTPS round trips, batched: one poll, one report and one heartbeat call for many tasks |

The [Self-Hosted Setup](../how-to/deploy-licensed-self-hosted.md) guide has measured numbers for both paths.

---

## Why the SDKs use the gateway, not Redis

We considered giving the 8 SDKs direct Redis access, as Crystal has, and decided to keep the gateway:

- **One implementation of the rules.** Retries, dead letters, leases, delayed jobs, durable waits and checkpoints are implemented once, in the gateway, and checked by one conformance suite (`script/sdk-conformance`). Eight copies of the Redis protocol would drift.
- **joobq-pro stays private.** The workflow engine's storage format is not a public interface, and the SDKs are.
- **Workers hold fewer secrets.** An SDK worker never holds the Redis credentials or the payload sealing keys; a leaked SDK token cannot read Redis or decrypt sealed fields at rest.
- **Licence and audit stay enforceable.** Enqueues and workflow starts are audited, and the console's queue controls (pause, concurrency limits) apply to SDK workers because they go through the gateway.

The cost is an HTTP round trip per poll and report. To serve more workers, run more `joobqui-selfhosted` instances behind a load balancer: they share all state through Redis and PostgreSQL.
