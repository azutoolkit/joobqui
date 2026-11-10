# SDKs: install and connect

Crystal applications use the JoobQ shards directly (`joobq`, and `joobq_pro` for Pro). The other eight languages use a
thin SDK in the joobqui repository (`sdks/<language>/`). **None is published to a package registry yet**: copy the SDK
into your project and reference it by path.

| Language | What to copy | How to reference it |
|---|---|---|
| Crystal | nothing: `shard.yml` dependencies `joobq` (MIT) and, for Pro, `joobq_pro` (private repository) | `require "joobq"` / `require "joobq_pro"` |
| Python | `sdks/python/joobq` (standard library only) | put its parent directory on `PYTHONPATH`, `from joobq import ...` |
| TypeScript | `sdks/typescript/src/index.ts` (Node built-ins) | import it by path |
| Ruby | `sdks/ruby/lib` | `require_relative ".../lib/joobq"` |
| Go | `sdks/go` (module `github.com/azutoolkit/joobq-sdk-go`) | `replace github.com/azutoolkit/joobq-sdk-go => ./path/to/copy` |
| Rust | `sdks/rust` (crate `joobq`) | `joobq = { path = "..." }` |
| Java | `sdks/java/src` (`io/joobq/JoobQClient.java`, JDK only) | compile it with your sources |
| PHP | `sdks/php/src/JoobQClient.php` (namespace `JoobQ`) | `require_once` |
| .NET | `sdks/dotnet/JoobQClient.cs` (namespace `JoobQ`) | copy it into the project folder |

## Reference the SDK

How a worker in each language references its SDK (the Crystal worker uses the `joobq` and `joobq_pro` shards):

<!--@include: ../snippets/sdk-install.md-->

## Connect

An SDK needs the server's origin and the SDK token (`JOOBQUI_SDK_TOKEN` on the server). Every call carries
`Authorization: Bearer <token>`. The examples read them from `JOOBQ_GATEWAY_URL` and `JOOBQ_SDK_TOKEN`:

<!--@include: ../snippets/worker.md-->

Register each job and workflow before starting: `register_job` adds a job (its queue joins the worker's queues),
`register_workflow` a workflow blueprint (its task queue joins them, and its steps' handlers are registered), and
`handle_job(job_type, handler)` adds a bare job handler by name (Python names; the other SDKs have the same calls in their
own style, as the tabs show). On start the worker registers its blueprints (`POST /sdk/blueprints`), then itself
(`POST /sdk/workers/register`), and runs up to `concurrency` tasks at once. It registers again every 10 seconds: that is
its heartbeat on the **Workers** page. At shutdown it deregisters (`POST /sdk/workers/:id/deregister`).

## How a worker runs

No handler waits for HTTP: the SDK's transport makes every gateway call beside the handlers.

```mermaid
sequenceDiagram
  autonumber
  participant W as SDK worker
  participant G as SDK gateway
  participant R as Redis
  W->>G: POST /sdk/blueprints (each workflow)
  W->>G: POST /sdk/workers/register
  loop the poller
    W->>G: POST /sdk/tasks/poll (timeout_ms 5000, up to concurrency + prefetch)
    G->>R: claim the task, record the lease
    Note over G,R: on an empty queue the poll waits, woken through pub/sub when a task lands
    G-->>W: leased tasks
  end
  par the heartbeater
    W->>G: POST /sdk/tasks/heartbeat (every third of lease_ttl_ms, every lease held)
  and the handlers
    W->>W: run up to concurrency tasks at once
  end
  W->>G: POST /sdk/tasks/ack (up to 100 outcomes, 5 ms after the first)
  G->>R: complete, retry with backoff, or dead letter
  W->>G: POST /sdk/workers/register (every 10 s: the Workers page heartbeat)
  W->>G: POST /sdk/workers/:id/deregister (on SIGTERM or SIGINT)
```

- **The poller** long-polls `POST /sdk/tasks/poll` (`timeout_ms` 5000) for as many tasks as fit in `concurrency +
  prefetch` (`prefetch` defaults to `max(1, concurrency / 2)`). A poll waiting on an empty queue is woken through Redis
  pub/sub the moment a task lands. Long-poll is the only delivery: `delivery_mode: "push"` is refused with `422`.
- **The acker** sends outcomes with `POST /sdk/tasks/ack`, up to 100 per call, once 100 are queued or 5 ms after the first.
  The outcome queue holds `4 x concurrency`; when it is full, handlers wait (back-pressure).
- **The heartbeater** renews every lease the worker holds with one `POST /sdk/tasks/heartbeat` every third of the lease
  (`lease_ttl_ms`, 30 s by default).
- A lease that is not renewed expires: the task is queued again with one retry used (a job with none left goes to the dead
  letter queue as `LeaseExpired`). Delivery is **at least once**, so make handlers idempotent.
- The single-task routes `POST /sdk/tasks/:token/heartbeat`, `POST /sdk/tasks/:token/complete` and
  `POST /sdk/tasks/:token/fail` stay, for tools and for code outside a running worker's transport; a handler's own
  `ctx.heartbeat()` uses the first for a step with `heartbeat_ms`.
- When the gateway cannot be reached or answers 5xx, the SDK waits 250 ms, doubling up to 5 s, and goes on.
- **Shutdown**: SIGTERM or SIGINT (or `stop()`) stops polling, runs what it holds, sends the outcomes and deregisters,
  within 30 s by default.

Python, Ruby and Rust use threads, Go goroutines, Java threads, .NET tasks, TypeScript async loops. **PHP** forks:
whenever ext-pcntl and ext-posix are loaded (whatever `concurrency` is) the worker is a parent that makes the gateway
calls and a pool of `concurrency` processes that run one task at a time. Each process is a copy of your booted
application made at the fork, so open connections lazily or in `onProcessStart: fn () => ...`, which each process calls
once before it takes tasks (like Resque's `after_fork`). A process whose hook throws logs the error and ends without a
task; the next one starts after a growing pause, and after 5 in a row the worker stops with an exception. Without
ext-pcntl or ext-posix it runs one task at a time in one process and does not call `onProcessStart`.

Every SDK follows the same rules, and every language is tested against a real server.
