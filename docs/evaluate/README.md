# Understanding JoobQ

JoobQ is three things that work together:

| Part | What it is | Licence |
|---|---|---|
| **JoobQ Core** (`azutoolkit/joobq`, a Crystal shard: `require "joobq"`) | Redis-backed queues and jobs: retries with backoff, a dead letter queue, delayed and scheduled jobs, cron schedules, throttling, middleware, field encryption | MIT |
| **JoobQ Pro** (part of the same shard from JoobQ 0.9.0: `require "joobq/pro"`) | A durable workflow engine (event-sourced histories in Redis), workflow schedules, rate limiting, unique jobs, batches, timeouts, metrics and alerting | MIT; no key |
| **JoobQUI** | The operator console and its API (`/api/v1`), and the SDK gateway (`/api/v1/sdk`) that the nine non-Crystal SDKs talk to. You host it yourself | MIT; no key |

All three are free to use. A JoobQUI server needs no licence key and no account with us, and it makes no call to JoobQ:
see [What runs where](./security-and-reliability.md#1-what-runs-where).

## How a job runs

A **Crystal** application uses the shard directly: its jobs and workflows run on JoobQ and the JoobQ Pro engine against
Redis. An application in **Python, TypeScript, Ruby, Go, Rust, Java, PHP, .NET or Elixir** uses a thin SDK that talks only to
the JoobQUI server's SDK gateway over HTTP(S) with one shared token (`JOOBQUI_SDK_TOKEN`):

1. A producer enqueues a job (`POST /api/v1/sdk/jobs`) or starts a workflow (`POST /api/v1/sdk/workflows`).
2. A worker long-polls `POST /api/v1/sdk/tasks/poll` for the queues it serves. A poll waiting on an empty queue is woken
   through Redis pub/sub the moment a task lands, so the worker needs no inbound endpoint.
3. The worker runs the handler and reports the outcome; the gateway retries a failure with backoff, sends an exhausted
   or non-retryable one to the dead letter queue, and re-queues a task whose lease expired (at least once delivery).

The gateway keeps the job and workflow rules in one implementation, tested against a real server in every language. SDK
workers never hold the Redis credentials or the sealing keys.

## Workflows

A workflow is code: a blueprint of steps, parallel groups, signal waits, timers and queries. The SDK worker registers
the blueprint when it starts (`POST /api/v1/sdk/blueprints`), and **the JoobQ Pro engine conducts each run**:
it decides every step (dependencies, retries, compensation, waits, timeouts) and sends each step to the workers of the
blueprint's task queue as a task of its own. See [Durable workflows](../develop/workflows/README.md).

## Core and Pro

The two names say where a feature comes from. **Pro** is JoobQ Pro, the part of the `joobq` shard a Crystal
application loads with `require "joobq/pro"`; **Core** is the rest. Neither needs a key, and a running JoobQUI server
always has both: workflows, batches, rate limits, the unique-job release modes, latency percentiles and alerts
included. The pages keep the Pro badge so that you can tell the two apart.

| Core | Pro |
|---|---|
| Jobs: enqueue, [batch enqueue](../develop/batches.md), delays, `run_at_ms`, `expires_ms`, `timeout_ms`, retries with backoff, non-retryable errors | [Workflows](../develop/workflows/README.md): steps conducted by the engine, sagas, signals, timers, queries, client reads, step options |
| [Unique jobs](../develop/unique-jobs.md) with `while_locked` (a `unique_key` held for `unique_ttl_ms`) | Unique jobs with `until_executing` and `until_executed` |
| [Queue throttling](../develop/throttling.md), pause, resume, concurrency | [Rate limiting](../develop/rate-limiting.md) (`rate_limit(key, limit, period_ms)`) |
| [Dead letters](../develop/dead-letters.md), [payload encryption](../develop/encryption.md), [worker middleware](../develop/middleware.md) | [Batches with completion callbacks](../develop/batches.md) (`create_batch`, and `JoobQPro::Batch` in Crystal) |
| [Job schedules](../develop/schedules.md) (cron or every, from code or YAML) | [Workflow schedules](../develop/schedules.md#workflow-schedules) |
| Accounts, roles, tokens, two-factor authentication, single sign-on, the audit log and its streaming, retention, `/metrics` | [Alert rules](../develop/alerts.md) and their notifications |
| | Search attributes, run history and archive, worker build ids, bulk workflow actions |

The full list, with the exact routes and fields, is the [Pro features index](../reference/pro-index.md), built from the code.

A Crystal application uses the `joobq` shard directly, on Redis: `require "joobq"` for Core, then
`require "joobq/pro"` for Pro. See [SDKs: install and connect](../develop/README.md#crystal).

## Where to go next

- [Architecture and deployment](./architecture.md): the processes, what lives in Redis and PostgreSQL, several instances.
- [Security and reliability brief](./security-and-reliability.md): where your data goes, what is guaranteed and what is not.
- [Feature matrix](../reference/feature-matrix.md): every feature, its edition and its languages.
