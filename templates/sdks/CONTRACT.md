# SDK worker contract

What every generated SDK (`sdks/<lang>`, rendered from `templates/sdks/<lang>`) must do against the gateway
(`/api/v1/sdk/*`, `src/services/api/resources/sdk_gateway.cr`). `script/sdk-conformance` checks each item through
`examples/conformance/<lang>/` and asserts by asking the API (`/api/v1/workflows`, `/api/v1/dlq`, `/api/v1/queues`,
`/api/v1/jobs`, `/api/v1/workers`), never by reading worker logs. Crystal is the reference: its jobs and workflows run on
JoobQ and the JoobQ Pro engine directly, and the SDKs must behave the same way.

Every call carries `Authorization: Bearer $JOOBQUI_SDK_TOKEN` (the server answers 503 `sdk_token_not_configured` when it
has none, 401 `sdk_token_required` for a wrong one).

JoobQ Pro (workflows, batches, rate limits, the unique release modes) is part of the server from 0.9.0 and needs no
key. Where this contract marks a route or an option **Pro**, a server before 0.9.0 answers `402 pro_required` when it
has no JoobQ Pro key; no later server does. An SDK may still meet such a server, so every SDK keeps mapping that code.

## Why the gateway (decided)

The 8 SDKs talk only to `/api/v1/sdk`; Crystal workers use JoobQ and JoobQ Pro against Redis directly, and the
self-hosted server reads the customer's Redis (`REDIS_URL`). Direct Redis access for the SDKs was considered and
declined:

- the job rules (retries, dead letters, leases, delayed jobs) have one implementation, the gateway's, and the
  workflow rules one, the JoobQ Pro engine's, checked by one conformance suite;
- the JoobQ Pro engine's storage format stays an internal detail;
- SDK workers never hold the Redis credentials or the sealing keys (`JOOBQUI_PAYLOAD_KEYS`);
- audit and control stay possible (enqueues and starts are audited; queue pauses and concurrency limits apply).

More throughput comes from more `joobqui-selfhosted` instances behind a load balancer (every instance runs the
sweeper; each change is claimed atomically), not from a separate gateway image. One shared `JOOBQUI_SDK_TOKEN`
(operator role, `/api/v1/sdk/*` only) serves every worker; there are no per-worker tokens.
Customer-facing explanation: `docs/workers/README.md`; measured throughput: `bench/BASELINE.md`.

## Running workers

A worker runs inside the customer's application. Boot the application as it boots for a web request (configuration,
database pools, clients), then start the worker in a process of its own, headless, the way Sidekiq runs a Rails app in
worker mode: handlers use the application's own singletons and dependency injection, and no SDK carries an application
object. A dependency that differs per tenant is looked up from the request context, in a middleware or the handler.

| Language   | Start a worker                                               | Request context in a handler |
|------------|--------------------------------------------------------------|------------------------------|
| Python     | `JoobQWorker(client, id, queues).start()`                    | `ctx.context`                |
| TypeScript | `new JoobQWorker(client, { workerId, taskQueues }).start()`  | `ctx.context`                |
| Ruby       | `JoobQ::Worker.new(client:, worker_id:, task_queues:).start` | `ctx.context`                |
| Go         | `joobq.NewWorker(client, id, queues).Run(ctx)`               | `ec.Meta`                    |
| Rust       | `Worker::new(client, id, queues).run()`                      | `ctx.context`                |
| Java       | `new JoobQWorker(client, id, queues).run()`                  | `ctx.context()`              |
| PHP        | `(new JoobQWorker($client, $id, $queues))->run()`            | `$ctx->context`              |
| .NET       | `await new JoobQWorker(client, id, queues).RunAsync()`       | `ctx.Context`                |
| Elixir     | `{JoobQ, url:, token:, queues:, workers:}` in a supervision tree | `job.context` (`JoobQ.Context.current()`) |

`context` is the request context the producer attached (`tenant_id`, `request_id`, `traceparent`, ...), the
counterpart of Rails' `CurrentAttributes`, which Sidekiq can carry with a job (opt-in in Sidekiq 7). Work a handler
starts through its context (`ctx.enqueue*`, `ctx.start*`, `ctx.create_batch`) carries that context on.

Elixir has no handler context object: `perform/1` gets the `JoobQ.Job` (`job.context`), and `JoobQ.enqueue/4`,
`enqueue_async/4`, `enqueue_many/2`, `create_batch/2` and `start_workflow/3` called in the handler's own process lay
the running job's context under the one you pass (`JoobQ.Context`, kept in the process dictionary, so a process the
handler spawns has none: pass `context: job.context` there).

PHP runs tasks in forked pool processes whenever ext-pcntl and ext-posix are loaded (whatever `concurrency` is), each a
copy of the booted application made at the fork. A connection opened before the fork would be shared by every process,
so open connections lazily or in `onProcessStart: fn () => ...`, which each pool process calls once before it takes tasks
(Resque's `after_fork`). When the hook throws, that process logs `joobq: onProcessStart failed: <message>` and ends
(SIGKILL: the parent's destructors and shutdown functions do not run in it) without taking a task; the parent starts the
next one after a pause that doubles from 0.25 s to 5 s, and after 5 such processes in a row `run()` deregisters and
throws. Without ext-pcntl or ext-posix the worker runs one task at a time in its own process and never calls the hook.

## Jobs

- **Define** a job with its name, queue, retries and sealed fields once; enqueueing it sends all of them.
- **Enqueue** now or later: `delay_ms` > 0 parks the job in JoobQ's delayed set. The gateway promotes due jobs itself, so
  a deployment without a Crystal `--worker` process still runs them.
- **Run at an absolute time:** `run_at_ms` (unix epoch milliseconds) schedules the job for a specific instant. It wins
  over `delay_ms`; a time at or before now runs immediately, and it is clamped to at most a year out. Every SDK exposes
  it in its enqueue options beside `delay_ms`, named the same way (`run_at_ms`, `runAtMs`, `RunAtMs`).
- **Deadlines** (the gateway enforces both): `expires_ms` sets the job's lifetime from when it is due (after its delay
  or at `run_at_ms`; nil uses JoobQ's configured default); a job still waiting when it expires is not handed out but
  moved to the dead letter queue with the error type `JobExpired`. `timeout_ms` bounds one run from the moment it is
  claimed: the lease ends at that deadline at the latest (renewals do not extend it), the run then fails as `JobTimeout`,
  which spends a retry like any failure, and a late `complete` answers 404. Every SDK
  exposes both in its enqueue options beside `delay_ms` (`expires_ms`/`timeout_ms`, `expiresMs`/`timeoutMs`,
  `ExpiresMs`/`TimeoutMs`).
- **Idempotent enqueue:** `unique_key` deduplicates for `unique_ttl_ms` (a job with a live key answers
  `status: "deduplicated"` and the duplicate is dropped). Every SDK exposes both. `unique_mode` chooses when the lock
  frees: `while_locked` (default, Core — the lock lives for its TTL), `until_executing` (Pro — freed when the job is
  claimed, so an identical job may be enqueued while this one runs) or `until_executed` (Pro — freed when the job
  completes successfully). A server before 0.9.0 answers `402 pro_required` to the two release modes without a JoobQ
  Pro key.
- **Sealed fields** (`encrypt_fields`) are sealed by the gateway with `JOOBQUI_PAYLOAD_KEYS` before the job is stored and
  opened again when it is leased. The handler sees plain values; Redis never holds them.
- **Outcome:** a returned value completes the job. An exception is reported with `fail`: retried while retries remain,
  otherwise it goes to the dead letter queue. A non-retryable error (`NonRetryableError`, `NonRetryableException`,
  `joobq.NewNonRetryableError`, `Error::NonRetryable`) goes to the dead letter queue at once.

## Rate limiting (Pro)

- **Reserve** a slot of a sliding-window limit with `POST /sdk/rate-limit` (`rate_limit` / `rateLimit` / `RateLimit`):
  send `{key, limit, period_ms}` and the gateway answers `{allowed, retry_after_ms}` — `allowed=true` means a slot was
  granted (consumed), `allowed=false` gives the milliseconds until one frees up. `key` is caller-owned (a tenant, a job
  class, anything). The call is atomic (check + consume in one step). It is a Pro feature: a server before 0.9.0 answers
  `402 pro_required` without a valid JoobQ Pro key. Developers call it to pace their own enqueues; it does not itself
  enqueue or block.

## Batches (Pro)

A **Pro batch** is a group of jobs with callback jobs enqueued when the group reaches a point. (`POST /sdk/jobs/batch`
is the Core bulk enqueue, a different thing.)

- **Create** one with `POST /sdk/batches` (`create_batch` / `createBatch` / `CreateBatch`): `{description?, jobs: [...],
  on_complete?, on_success?, on_failure?}`. `jobs` holds 1 to 1000 members, each what `POST /sdk/jobs` takes; each
  `on_*` is a callback job of the same shape (queue, job_type, payload, context, max_retries, expires_ms, timeout_ms).
  One call creates, fills and seals the batch: no member can be added later. The whole body is at most 256 KiB (the
  API's `MAX_BODY_BYTES`, `413` above it), which bounds a batch of large payloads before the 1000-member limit. The
  answer is `201 {batch_id, total, jobs: [{jid, queue, status}]}`. The record and every member are written in one Redis
  transaction (MULTI/EXEC): a batch exists with all of its members or not at all. One audit row (`sdk.batch.create`,
  naming the batch id).
- **Refusals** (`422`, all or nothing, as for `/sdk/jobs/batch`, naming the job: `jobs[3]: ...`, `on_failure: ...`):
  - a member with a `unique_key` (`batch_member_unique`: a deduplicated member would never finish, and neither would
    its batch); two members with the same `jid`;
  - a callback with `encrypt_fields` (it waits in the batch record, unsealed, until it fires), a `unique_key` or a
    `unique_mode` (it is written by a Redis script that takes no lock), a `delay_ms` or a `run_at_ms` (it runs when the
    batch gets there). A callback's `expires_ms` counts from when it is enqueued.
  - a callback whose `queue` names a Redis key that is not a queue. If that key turns into another kind of key later,
    the callback is not written (and not marked written): the server logs it, and the next outcome tries again.
- **Counting:** a member counts once, when it completes or is dead-lettered (a failure with no retry left, a
  non-retryable error, a lease that expired with no retry left, a job that expired before it ran). A retry is not an
  outcome. An outcome reported twice (at-least-once delivery, a retried call) counts once; a jid that is not a member
  counts nowhere.
- **Callbacks:** `on_failure` is enqueued at the first dead member, `on_complete` when every member is counted, and
  `on_success` then too when no member is dead. Each callback is written exactly once: its whole job document is built
  and validated when the batch is created, and the Redis script that counts the outcome making it due also marks it
  fired, fills in its times (Redis `TIME`) and pushes it onto its queue, in one step. A crash, a timeout or a retried
  call can neither lose it nor write it twice. It is an ordinary job that any worker of its queue runs, with `"batch":
  {id, kind, total, succeeded, failed}` set in its payload (replacing a `batch` key of your own; a payload that is not
  an object is kept under `value`) and the jid `batch-<sha256 of "<batch id>:<kind>">`. When several are due at once
  they are enqueued `on_failure`, `on_success`, `on_complete`; when they run is up to the workers.
- **Context:** `create_batch` takes a batch-level `context`, merged key by key into each member's and callback's own
  context, whose keys win. On a handler's context (`ctx.create_batch`, ...) the handler's `ctx.context` is the base and
  a `context` you pass is laid over it. Every SDK merges the same way.
- **Read** the progress with `GET /sdk/batches/:id` (`get_batch` / `getBatch` / `GetBatch`): `{batch_id, description,
  status, total, pending, succeeded, failed, created_at, finished_at}`; `status` is `pending`, then `success` (none
  dead) or `complete`. It is a read and writes nothing. An id that is not a UUID, or an unknown batch, answers 404.
- Both routes are Pro: a server before 0.9.0 answers `402 pro_required` to them without a JoobQ Pro key that covers
  batches. There, a batch created under a key still counts its members and fires its callbacks if the key lapses before
  it finishes (they are written by the gateway); only the two routes answer 402 then.
- **Go:** `EnqueueJobInput.MaxRetries` is `omitempty`, so `0` is not sent and the server's default (3) applies. For a
  job that must not be retried, return `joobq.NewNonRetryableError` from its handler.
- **Limits:** a batch is kept at least 30 days after its creation and after its last outcome; when a member is due
  later (`delay_ms`, `run_at_ms`) or lives longer (`expires_ms`), until its due time plus its lifetime plus 7 days. An
  outcome that finds no record (past that) is not counted, and the gateway logs a warning with the batch id. A dead
  member that the console re-drives does not change a batch that already counted it; a member deleted from its queue in
  the console never reports, so its batch stays `pending`. The callbacks' queues are named in the record and written by
  the script, which, like the rest of the gateway, needs a single Redis (no Cluster). Crystal code uses
  `JoobQPro::Batch` directly.

## Schedules

- **Register** a cron or recurring job schedule with `POST /sdk/schedules` (`register_schedule` / `registerSchedule` /
  `RegisterSchedule`), idempotent by `name`: re-registering the same name updates it in place. Pass exactly one of
  `cron` (a 5- or 6-field expression) or `every` (a `"<count> <unit>"` interval, e.g. `"30 seconds"`, `"5 minutes"`),
  plus `queue`, `job_type`, and optionally `timezone`, `payload`, `max_retries`, `encrypt_fields`, `unique_key`. The
  gateway answers `{id, name, kind, created}`.
- The schedule fires server-side (the web process runs the runner), enqueuing the job onto `queue` on each tick; a
  worker subscribed to that queue runs it. Editing, pausing and deleting schedules are console/admin operations and are
  **not** part of the SDKs. Workflow schedules (`kind: "workflow"`) are a Pro feature and not exposed by the SDK clients.

## Workflows

A workflow is code: a blueprint of nodes. **The JoobQ Pro engine conducts every run** (as it does a Crystal
workflow's); an SDK worker never runs a workflow, only its steps. The gateway compiles the blueprint into an engine
definition on the blueprint's `task_queue`, the engine decides every step (dependencies, retries with backoff, compensation, signal waits, timers, the workflow timeout)
and sends each step to the SDK workers of that queue as its own task:

- `kind: "activity"` with `name: "<workflow>/<step>"`, `kind: "compensation"` with `name: "<workflow>/<step>/compensate"`,
  or `kind: "update"` with `name: "<workflow>/@update/<update>"` (an update handler, below);
- `payload` is the **run's input** and `checkpoints` the outputs of the completed steps: the worker resolves the step's
  references against them (as below) and runs the step's handler **once**, then completes or fails the task like a job
  (`retryable: false` for a non-retryable error, which stops the step's retries);
- the engine retries a failed attempt by the step's `retry` policy; a worker that dies holding a step loses its lease,
  which fails that attempt as retryable (`LeaseExpired`), so a step is run again after a crash only if it declares
  retries (as in Crystal);
- the run's output is the engine's (each step's output by name);
- one attempt of a step may run up to 24 hours (a dead worker is noticed sooner, by its lease); a run's steps go to
  its blueprint's `task_queue`; the engine's queue names are refused for jobs,
  schedules and polls: `wf_activities` and `<namespace>.wf_activities`, each with any `~<set>` or `:<task queue>` suffix.

Options the engine enforces:

| Option | On | Engine meaning |
|--------|----|----------------|
| `after: [step, ...]` | `step`, `wait_for`, `timer`, `child` | Also wait for these earlier steps, on top of what precedes the node (the Crystal DSL's `after:`): a `parallel` branch can wait for a sibling. An unknown step or a cycle is refused (422). |
| `timeout_ms` | `step` | How long one attempt may run (default 24 h); a timed-out attempt is retried by the policy. |
| `heartbeat_ms` (≥ 1000) | `step` | How long the handler may go without calling `ctx.heartbeat()`. The task carries `heartbeat_ms`; `ctx.heartbeat()` then also sends `POST /sdk/tasks/:token/heartbeat` (at most every third of it). Only that call is a heartbeat to the engine: the worker's own lease renewals (`POST /sdk/tasks/heartbeat`) are not, so a handler that hangs in a live worker is timed out. |
| `schedule_to_start_ms` (≥ 1000) | `step` | How long the step may wait for a worker to take it. |
| `retry.non_retryable: [type, ...]` | `step` | Error types that end the step at once, matched exactly against the `error_class` the worker reports: Python, Java, .NET the simple class name; Elixir the exception's module name (`inspect(module)`, e.g. `MyApp.CardDeclined`); Ruby `error.class.name` and PHP `get_class` (with their module or namespace, e.g. `Billing::CardDeclined`, `App\CardDeclined`); TypeScript `err.name` (set `this.name` in the error's constructor); Go the type's name (pointers removed, no package); Rust the error's `class` (`Error::with_class`). |
| blueprint `timeout_ms` | workflow | The whole run's deadline: the run ends `timed_out`. None by default. |
| `only_if: ref` | `step`, `wait_for`, `timer`, `child` | Run the node only when the reference is truthy (not null, false or ""); otherwise it is `skipped` and later references to its output are null. |
| `compensate:` | `wait_for`, `timer`, `child` (as on `step`) | Undo a wait, timer or child that completed when the run fails; the input defaults to its output. The activity is `<workflow>/<node>/compensate`. |
| `child(name, workflow, input:)` | node kind `child` | Start another workflow (any registered one, SDK or Crystal) and wait for it; the node's output is the child run's output, its failure the node's (it is not retried: give the child's own steps retries, and the child workflow a `timeout_ms` for a deadline; `retry` and `timeout_ms` on a child are refused). The child must be registered before a run reaches the node, or the engine quarantines the parent run. The child's steps see the parent's `ctx.context`. |
| `continue_as_new(input:, only_if:, max_runs:, max_events:)` | workflow | When the run ends and `only_if` holds, it closes `continued_as_new` and a fresh run starts with `input` (the same input by default), at most `max_runs` runs; the next runs keep the first run's `ctx.context`. |
| `scope(name, timeout_ms:, non_cancellable:) { ... }` | node kind `scope` | A cancellation scope: its children run in sequence (they may be groups) and can be cancelled as a unit from the console or API (`POST /api/v1/workflows/:id/scopes/:scope/cancel`) or after `timeout_ms` from its first step's start, while the run goes on. Steps not started are cancelled, running ones are waited for (`ctx.heartbeat()` answers true: stop early), completed ones with a `compensate` are compensated; a cancelled step counts as finished with a null output. `non_cancellable: true` is cleanup that still runs when the workflow is cancelled, times out or fails (it cannot have a `timeout_ms`). Scopes do not nest; `after`, `only_if`, `compensate` and `gate` go on its steps, not on the scope. |
| `change(id, min:, max:)` and `gate: {change, min?, max?}` | workflow; `step`, `wait_for`, `timer`, `child` | Versioning: a run's version of a change is fixed when it first reaches a gated node (a fresh run takes `max`; `min` defaults to 0, `max` to 1). A gated node runs only when that version is within its `min..max` (open ended where absent, at least one given), else it is `skipped`. Raise `min` only once no open run is on an older path. A gate on an undeclared change, or one that admits neither the change's `max` nor (when its `min` is 0) version 0, is refused (422). |
| `update(name, handler?, validate:, message:, input:, result:, timeout_ms:)` | workflow | An update handler, sent with `POST /sdk/workflows/:id/updates` (`update_workflow`). `validate` (a reference) must be truthy or the update is `rejected` with `message`. With a handler, the engine runs it as the activity `<workflow>/@update/<name>` (its payload is `input`, by default `${update.input}`; it is not retried; `timeout_ms` defaults to 30 s) and its return value is the result; without one, `result` (a template, default `${update.input}`) is. These references may also read `${update.input...}`, `${update.name}` and `${update.id}`. `message` is text stored in the blueprint: never put runtime data in it. `result` with a handler, `input` or `timeout_ms` without one, and `message` without `validate` are refused (422). `update_id` and update names are letters, digits, `_` and `-`. |

A child's `input`, `continue_as_new`'s `input` and an update's `input` and `result` are resolved by the engine, not by
SDK code, so they carry only
references: a `${...}` string, or objects and lists of them (`{"x": "${steps.pre.output.x}"}`). A literal value is
refused (422); compute a constant in a step and refer to its output. What the engine resolves when a node starts (its
`only_if`, a child's `input`) may only read steps that run before it (its dependencies, through order or `after:`): a
parallel sibling or a later step is refused. `continue_as_new` with `max_events` may continue a run in the middle, so
its `input` may then only use `${input...}`.

An SDK talks to a server of its own version or later: an older server drops the fields it does not know.

Every worker of a task queue whose blueprints use `heartbeat_ms` must run an SDK that beats (this release or later):
an older worker ignores the task's `heartbeat_ms`, never beats, and its steps are timed out.

Every process that conducts JoobQ Pro workflows on the same Redis (Crystal workers included) must run JoobQ Pro 0.4.1
or later (from JoobQ 0.9.0 the engine is part of JoobQ): an older engine ignores the task queue and would send SDK
steps to Crystal workers. Node kinds (the engine runs the waits, timers and groups; a worker runs only `step`s):

| Node | Behaviour |
|------|-----------|
| `step(name, activity, input:, retry:, compensate:)` | A step task for the worker: its handler runs with the resolved input. The engine retries it by `retry` (attempts, initial delay, backoff, maximum). |
| `wait_for(name, signal:, timeout_ms:)` | Waits for a signal sent to the run (`POST /sdk/workflows/:id/signal` or the console; one sent before the wait is kept and consumed when it starts). Its output is the signal's payload; past `timeout_ms` the engine times the step out. |
| `timer(name, for_ms:)` | Waits for a time. |
| `parallel { ... }` | Its children start together; what follows waits for every branch. |
| `sequence { ... }` | Its children run in order. |
| `query(name, ref)` | Declares a query, answered by the server from the run's input and its steps' outputs (below). |

- **References** resolve against the workflow input and the outputs of the completed steps (`task.checkpoints`):
  `input()`, `input("k")`, `output("step")`, `output("step", "k")`, `ref("steps.a.output.k")`. A reference to an
  unknown or later step is an error when the blueprint is built.
- **Compensation:** when the run fails, the engine sends the compensations of the completed steps that declare one, in
  reverse order, as `compensation` tasks; the input defaults to the step's output, or is the `compensate` input
  reference.
- **Output:** the run's output is the engine's.

### Blueprint registration

At start, before it registers itself, the worker sends each registered workflow's blueprint with
`POST /sdk/blueprints` `{name, sdk_language, worker_id, blueprint}`:

```json
{"name": "checkout", "version": 1, "task_queue": "workflows", "timeout_ms": 3600000,
 "continue_as_new": {"input": {"cursor": "${steps.reserve.output.next}"}, "only_if": "${steps.reserve.output.more}", "max_runs": 100},
 "changes": [{"id": "new_tax", "min": 0, "max": 1}],
 "updates": {"set_address": {"handler": true, "validate": "${update.input.street}", "message": "street is required"},
             "note": {"result": {"noted": "${update.input}"}}},
 "queries": {"total": "${steps.charge.output.amount}"},
 "nodes": [
   {"name": "reserve", "kind": "step", "activity": "reserve_stock", "references": ["${input.sku}"],
    "timeout_ms": 30000, "heartbeat_ms": 5000, "schedule_to_start_ms": 60000,
    "retry": {"attempts": 3, "initial_ms": 100, "backoff": 2.0, "maximum_ms": 1000, "non_retryable": ["OutOfStock"]},
    "compensate": {"activity": "release_stock", "references": ["${steps.reserve.output}"]}},
   {"name": "gift_wrap", "kind": "step", "references": ["${input}"], "only_if": "${input.gift}"},
   {"name": "invoice", "kind": "child", "workflow": "invoicing", "input": {"order": "${steps.reserve.output}"}},
   {"name": "tax", "kind": "step", "references": ["${input}"], "gate": {"change": "new_tax", "min": 1}},
   {"name": "loyalty", "kind": "scope", "timeout_ms": 60000, "children": [
     {"name": "award_points", "kind": "step", "references": ["${input}"], "heartbeat_ms": 5000}]},
   {"name": "parallel_2", "kind": "parallel", "children": [{"name": "charge", "kind": "step", "references": ["${input}"]},
     {"name": "receipt", "kind": "step", "references": ["${input}"], "after": ["charge"]}]},
   {"name": "approval", "kind": "wait_for", "signal": "approve", "timeout_ms": 60000},
   {"name": "cool_off", "kind": "timer", "for_ms": 1000}]}
```

- A step sends the references its input makes (`["${input}"]` for the whole input), never the literal values around
  them. `activity` is the handler's name where the language has one (a named function or class), else null.
- The gateway keeps only these fields, checks them (unique node names, references to steps the blueprint has, query
  names other than `state` and `steps`, else 422; a name a Crystal workflow uses is refused with 409) and versions the blueprint by the SHA-256 of its canonical JSON (sorted keys):
  `{name, blueprint_hash, created, definition}`. A known hash changes nothing (`created: false`). A new one is kept
  beside the old ones (`joobqui:sdk:blueprints:<name>`, the newest 50) and is compiled into an engine definition of its
  own (`definition`) carrying its queries: runs started from then on are pinned to it, runs in flight keep theirs. A
  start (`POST /sdk/workflows`) runs the newest one; a name with no blueprint is refused (422).
- A blueprint the gateway refuses (4xx) is logged and not sent again; a 5xx or a network error is retried with the
  worker's registration.
- The console then shows an SDK run with the blueprint's structure: every node (also those not run yet), each depending
  on the nodes before it (a parallel group's branches all start after what precedes it, and what follows waits for every
  branch), with its kind, signal, activity and retry attempts.

### Queries

`POST /api/v1/workflows/:id/query {name}` (the console's query box, operator) answers a blueprint's query on the server:
the reference is resolved against the run's input and its steps' outputs with the same rules as a step input
(`${input...}`, `${steps.<step>.output...}`), by the engine's `Query.run`, so no worker is asked and a closed run still
answers. A step that has not run answers `null`; an unknown query is a 404. `state` and `steps` are the built-in queries
every run answers. Values with secret-looking names are masked, as everywhere in the API. A query that needs code (a
computed answer) is not supported: it would need a round-trip to a live worker that holds the run, which a closed or
waiting run does not have.

### Client reads (Pro)

A producer reads and annotates its runs through the gateway; every route is Pro (a server before 0.9.0 answers
`402 pro_required` without a JoobQ Pro key), answers 404 for an unknown run, and masks secret-looking payload fields
like the console:

| SDK call | Route | Answer |
|----------|-------|--------|
| `describe_workflow(id)` | `GET /sdk/workflows/:id` | the run: `{id, name, status, closed, run, started_at, closed_at, continued_to, output, failure, attributes, queries}` |
| `workflow_result(id, wait_ms)` | `GET /sdk/workflows/:id/result?wait_ms=` | the same shape for the run at the end of the continue-as-new chain, after waiting up to `wait_ms` (0..25000) for it to close; `closed: false` means the wait ended first |
| `workflow_history(id, after_seq, limit)` | `GET /sdk/workflows/:id/history?after_seq=&limit=` | `{items: [{type, data, step_id, attempt, ts, seq}]}` oldest first (SDKs return the list) |
| `query_workflow(id, name)` | `POST /sdk/workflows/:id/query {name}` | `{result}` as in Queries above (SDKs return the answer) |
| `upsert_workflow_attributes(id, set, remove)` | `POST /sdk/workflows/:id/search-attributes {set?, remove?}` | `{id, attributes}`: the open run that changed (409 when the chain is closed); names must be registered (`JOOBQUI_WORKFLOW_ATTRIBUTES` or the console) |

`status` is the engine's in snake case (`pending`, `running`, `completed`, `failed`, `terminated`, `cancelled`,
`timed_out`, `continued_as_new`); `closed` is true for every status but `pending` and `running`. Ids are sent as one
URL path segment (percent-encoded).

## Worker middleware

`worker.use(mw)` (`use_middleware` in Rust, where `use` is a keyword) adds a middleware and returns the worker, so calls
chain. A middleware receives the handler context and a `next` function, `mw(ctx, next)`:

- the first one registered is the outermost; the task's handler is the innermost call;
- the chain wraps one task: a job, or one workflow step (an `activity`, `compensation` or `update` task);
- a middleware may run code around `next`, change the output `next` returns, or not call `next` at all: what it returns
  is acknowledged as the task's output;
- it may catch the handler's errors, and what it returns then is acknowledged as the output.

`script/sdk-conformance` (`worker_middleware`) checks the order, the output wrapping and the short-circuit. The Crystal
reference's JoobQ middleware is a different contract (it wraps each activity and returns no output), so it is not run
there.

## Worker loop

Long-poll is the only delivery. A poll waiting on an empty queue is woken through Redis pub/sub the moment a task lands
there, the way a JoobQ worker blocked in `BLMOVE` is, so a worker needs no inbound HTTP endpoint and the gateway sends
nothing to it: `POST /sdk/workers/register` refuses `delivery_mode: "push"` (422). `script/sdk-conformance`
(`poll_wakeup`) checks that an idle worker starts a new job within 250 ms.

- `start`/`run` registers the worker (language, version, queues, concurrency, service, team), then runs up to
  `concurrency` tasks at once. It registers again every 10 seconds (its heartbeat in the Workers page).
- **No handler waits for HTTP.** Every gateway call a running worker makes is made beside the handlers, by its
  transport:
  - the **poller** long-polls (`timeout_ms` 5000) for as many tasks as fit in `concurrency + prefetch` (`prefetch`
    defaults to `max(1, concurrency / 2)`), into a buffer the handlers take from. After an empty long poll it polls again
    at once (the gateway already waited, and answers as soon as a task arrives); when it holds all it may, it waits for a
    handler to finish, not for a timer.
  - handlers queue their **outcome** and take the next task. The **acker** sends the queue with `POST /sdk/tasks/ack`:
    up to 100 outcomes per call, once 100 are there or `ack_linger` (5 ms) after the first, and at shutdown. A task stays
    leased (and renewed) until its outcome is acknowledged; a call that fails (network, 5xx) is sent again (250 ms,
    doubling up to 5 s), an item the gateway refuses (its lease is gone) is not. The queue holds `ack_buffer`
    (`4 x concurrency`) outcomes: when it is full, handlers wait for it (back-pressure), nothing grows without limit.
  - the **heartbeater** renews every lease the worker holds (buffered, running, waiting for its ack) with one
    `POST /sdk/tasks/heartbeat` every third of the lease (`lease_ttl_ms`, 30 s by default). `ctx.heartbeat()` answers
    what the last renewal said (`cancel_requested`) without waiting for the gateway (PHP, which runs no heartbeater
    thread, calls the gateway). For a task with
    `heartbeat_ms` it also calls `POST /sdk/tasks/:token/heartbeat` itself, at most every third of `heartbeat_ms`:
    that call is made from the handler and waits for the gateway. A failed call is ignored; the beat of the next
    window tries again, and the engine's deadline decides.
- How each language runs it: Python, Ruby and Rust threads and queues (`queue.Queue`, `SizedQueue`, `mpsc`), Go
  goroutines and channels, Java threads and `BlockingQueue`s, .NET `Task`s and `Channel<T>`, TypeScript async loops on
  the event loop, Elixir supervised OTP processes (poller, acker, heartbeater) and a Finch pool. PHP: the parent process runs the transport with `curl_multi` and hands tasks to its pool processes over
  pipes (below).
- Connections are kept alive (Python one `http.client` connection per thread, Ruby one `Net::HTTP` per thread, Go an
  `http.Transport` keeping 64 idle connections, Java `HttpClient` over HTTP/1.1, .NET `HttpClient`, Rust a `ureq`
  agent, Node `fetch`, Elixir Finch's connection pool, PHP one curl handle per process).
- A lease that is not renewed expires: the gateway queues the task again (attempt + 1, one retry used; a job with none
  left goes to the dead letter queue as `LeaseExpired`). Delivery is at least once: a worker killed before its outcome
  was acknowledged has the task run again.
- When the gateway cannot be reached or answers 5xx, it waits 250 ms, doubling up to 5 s, and goes on.
- **Shutdown:** SIGTERM or SIGINT (or `stop()`) stops polling, runs what it holds (also the buffered tasks: leaving them
  to their leases would use a retry), sends the outcomes, then deregisters, within 30 s by default (`drain_timeout`);
  what is still unsent then is left to its lease.
- PHP (no threads) forks: with ext-pcntl and ext-posix the worker is a parent and a pool of `concurrency` processes (also
  for `concurrency` 1), each running one
  task at a time. The parent makes every gateway call (the transport above, with `curl_multi`), hands each task to a free
  process over a pipe and gets its outcome back; while the outcome queue is full it hands out none. It
  replaces a process that died (what it held is left to its lease) and on SIGTERM/SIGINT drains as above (the pool
  processes ignore the signal; the parent ends them once they are done). Processes share no
  state: each is a copy of the booted application made at the fork, and a connection opened before the fork is shared, so
  open connections lazily or in `onProcessStart` (called once in each pool process before it takes tasks; a process whose
  hook throws ends without a task, is replaced with a growing pause, and 5 in a row stop the worker, see "Running
  workers"). Without ext-pcntl or ext-posix the worker runs one task at a time, makes its calls itself and does not call
  `onProcessStart`.
  The other SDKs run `concurrency` tasks concurrently in one process.

## SDK version header

- Every gateway request (producer, worker and client calls alike) carries exactly one `X-JoobQ-SDK: <lang>/<version>`:
  `<lang>` is the `sdk_language` the worker registers with, `<version>` the SDK's own version constant (the
  repository's version when it was generated). It is set in the one place the SDK sets its other fixed headers, and an
  application's extra headers cannot replace or repeat it.
- Every authenticated gateway answer carries `X-JoobQ-Server: <version>` (not the 401 and 503 token answers, nor the public
  `GET /sdk/openapi.json`). The gateway logs once per language and version, per server process (up to 256 pairs), an SDK whose
  `MAJOR.MINOR` is older than its own; only when `JOOBQUI_SDK_MIN_VERSION` is set (it is not by default) does it refuse an SDK below it with
  426 `sdk_too_old`. A call without the header, or with a garbled one, is served as before.
- **A 426 is final.** Every SDK has a typed error for it (`SdkTooOldError` / `SdkTooOldException`; in Python, TypeScript, Ruby,
  Go, Java, PHP and .NET a subclass of the SDK's gateway error; in Rust an `Error` with class `SdkTooOldError`; in Elixir
  `JoobQ.SdkTooOldError`). It carries the status (426), the code `sdk_too_old`, the server's message and the details
  `min`, `server` and `sdk`. Any 426 is this error, also when its body cannot be read (empty code and details). The server's
  text is untrusted: the SDK removes control and format characters, collapses whitespace and cuts it at 300 characters
  before it goes into the error or a log line. A call that gets it is made once, never retried or backed off.
- **The worker stops.** A 426 on any of its calls (registration, blueprints, poll, outcomes, heartbeat) makes it stop starting
  work: it logs once (the server's message; a 426 without the `sdk_too_old` code says that a proxy may be answering), sends no
  more outcomes, does not drain and does not deregister (the gateway refuses that too), and leaves every lease to expire; a
  handler already running is not killed. A call in flight ends on its own: a long poll after its timeout (5 s), except where the
  SDK can cancel it (Go, .NET, Elixir). A 426 that arrives while the worker drains for a normal stop ends the drain the same
  way. The call that runs the worker raises or returns the error (the process exits non-zero), and a later `stop()` is safe.
  A worker object is not started again after that; build a new one.
- **API notes.** Java: `JoobQWorker.run()` also throws the checked `SdkTooOldException` (a callers' `throws InterruptedException`
  alone no longer compiles). Rust: `Error` has a new public field, `sdk_too_old`. Elixir: a call can return
  `{:error, %JoobQ.SdkTooOldError{}}`, which is not a `%JoobQ.Error{}` (it has the same fields and `reason: :sdk_too_old`), and
  an instance exits with `{:shutdown, %JoobQ.SdkTooOldError{}}`, which its `restart: :transient` child spec does not restart.
- `script/sdk-conformance` checks the header on every call a worker makes through a recording proxy (`sdk_header`) and the
  worker's behaviour against a proxy that answers 426 to every call, to the poll, and to the outcome call (`sdk_too_old`).

## Error codes

- Every error the gateway answers on `/api/v1` carries the registry's code when it has one: `{"error":{"code":"unauthenticated",
  "jq_code":"JQ-8nn","docs_url":"https://azutoolkit.org/docs/joobqui/reference/error-codes#<jq_code>",...}}` (`errors/codes.json` is the one list; JoobQ, JoobQ Pro,
  the console and the SDKs share it). The SDKs keep `code` (the string code) and `jq_code` on their gateway error and build
  `docs_url` themselves as `https://azutoolkit.org/docs/joobqui/reference/error-codes#<jq_code>`: a `jq_code` that is not `JQ-` and three or four digits is ignored,
  and a `docs_url` in the body is never used. Parsing never throws: a body that is not that shape leaves the fields empty and the
  error behaves as before. When a `jq_code` is present the error's message ends with ` [JQ-xxx] https://azutoolkit.org/docs/joobqui/reference/error-codes#JQ-xxx`
  exactly once (the convention JoobQ's own coded errors use), after the server's text has been cleaned as above; the typed 426
  error is one of these, so the worker's single stop line carries the code too.
- Two codes belong to the SDKs themselves: `JQ-901` (a worker leased a task whose job type has no registered handler: the failure
  it reports ends with ` [JQ-901] https://azutoolkit.org/docs/joobqui/reference/error-codes#JQ-901`) and `JQ-902` (the gateway refused a workflow blueprint with a 4xx:
  the line the worker logs ends with ` [JQ-902] https://azutoolkit.org/docs/joobqui/reference/error-codes#JQ-902`; the worker goes on, only a 426 stops it). A new
  SDK code is added to the registry first, then to every SDK (`spec/sdk_error_codes_spec.cr` fails until all nine name it).
- Names per language: Python and Ruby (`jq_code`, `docs_url`), Go (`JqCode`, `DocsURL`), Java (`jqCode`, `docsUrl`), PHP (`jqCode`, `docsUrl`), .NET
  (`JqCode`, `DocsUrl`), TypeScript (`jqCode`, `docsUrl`), Rust (`jq_code`, `docs_url()`), Elixir (`jq_code`, `docs_url` on
  `JoobQ.Error` and `JoobQ.SdkTooOldError`). API notes: Rust's `Error` has two new public fields (`code`, `jq_code`), so a struct
  literal of it no longer compiles; in Go `SdkTooOldError` takes `Code` and `Message` from the embedded `GatewayError`; in Java the
  `code` field moved up to `GatewayException`; in .NET `SdkTooOldException`'s constructor gained a trailing optional `jqCode`.
- `script/sdk-conformance` (`error_codes`, and the log line of `sdk_too_old`) checks them in every language.

## Batched calls

- `POST /sdk/tasks/ack` `{worker_id, items: [{token, outcome: "complete", output} |
  {token, outcome: "fail", error_class, error_message, retryable, sdk_language, stack_frames, raw_stacktrace}]}` (1 to 100): each item is settled as `complete` or `fail` would settle it and gets its own
  `{lease_token, status, error}`; a refused item (`not_found`, `lease_owner_mismatch`, `invalid_request`) changes nothing.
- `POST /sdk/tasks/heartbeat` `{worker_id, lease_ttl_ms, leases: [{token}]}` (at most 500): each lease
  renewed as `POST /sdk/tasks/:token/heartbeat` would, `{lease_token, cancel_requested, lease_until_ms, error}` each.
- `POST /sdk/jobs/batch` `{jobs: [...]}` (1 to 500), each what `POST /sdk/jobs` takes; one audit row for the batch.
  Every SDK's client has it as `enqueue_many` (`enqueueMany`, `EnqueueMany`, `EnqueueManyAsync`).
- `enqueue` answers once the job is stored. `enqueue_async` (`enqueueAsync`, `EnqueueAsync`) does not make the caller
  wait (a future, a promise, a channel or a thread); TypeScript's and .NET's `enqueue` are asynchronous already, and
  PHP has none.
- The single-task routes (`/sdk/tasks/:token/heartbeat`, `/complete`, `/fail`) stay, for tools and for code outside a
  running worker's transport.

## Error reports

`POST /sdk/tasks/:token/fail` carries `error_class`, `error_message`, `retryable`, `sdk_language`, `stack_frames`
(`[{file, line, function}]`, innermost first as the language prints them) and `raw_stacktrace` (the language's own text).
The DLQ view (`frontend/utils/stack-trace.ts`) shows them as `type`, `message`, frames and the raw trace.
