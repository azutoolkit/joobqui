# SDK worker contract

What every generated SDK (`sdks/<lang>`, rendered from `templates/sdks/<lang>`) must do against the gateway
(`/api/v1/sdk/*`, `src/services/api/resources/sdk_gateway.cr`). `script/sdk-conformance` checks each item through
`examples/conformance/<lang>/` and asserts by asking the API (`/api/v1/workflows`, `/api/v1/dlq`, `/api/v1/queues`,
`/api/v1/jobs`, `/api/v1/workers`), never by reading worker logs. Crystal is the reference: its jobs and workflows run on
JoobQ and the JoobQ Pro engine directly, and the SDKs must behave the same way.

Every call carries `Authorization: Bearer $JOOBQUI_SDK_TOKEN` (the server answers 503 `sdk_token_not_configured` when it
has none, 401 `sdk_token_required` for a wrong one).

## Why the gateway (decided)

The 8 SDKs talk only to `/api/v1/sdk`; Crystal workers use JoobQ and JoobQ Pro against Redis directly, and the
self-hosted server reads the customer's Redis (`REDIS_URL`). Direct Redis access for the SDKs was considered and
declined:

- the job and workflow rules (retries, dead letters, leases, delayed jobs, durable waits, checkpoints) have one
  implementation, the gateway's, checked by one conformance suite;
- joobq-pro's storage format stays private;
- SDK workers never hold the Redis credentials or the sealing keys (`JOOBQUI_PAYLOAD_KEYS`);
- licence and audit control stay possible (enqueues and starts are audited; queue pauses and concurrency limits apply).

More throughput comes from more `joobqui-selfhosted` instances behind a load balancer (every instance runs the
sweeper; each change is claimed atomically), not from a separate gateway image. One shared `JOOBQUI_SDK_TOKEN`
(operator role, `/api/v1/sdk/*` only) serves every worker; there are no per-worker tokens. The gateway is checked
before the licence, so SDK workers keep running when a licence lapses. Customer-facing explanation:
`docs/explanation/how-workers-run-your-code.md`; measured throughput: `bench/BASELINE.md`.

## Application context

A worker is built once with the application's own container (database pools, clients, configuration) and hands it to
every job, activity and compensation it runs:

| Language   | Worker option                          | In a handler            |
|------------|----------------------------------------|-------------------------|
| Python     | `JoobQWorker(..., app_context=app)`    | `ctx.app`, `ctx.context` |
| TypeScript | `new JoobQWorker({ ..., app })`        | `ctx.app`, `ctx.context` |
| Ruby       | `JoobQ::Worker.new(..., app: app)`     | `ctx.app`, `ctx.context` |
| Go         | `joobq.NewWorker(client, id, queues, app)` | `ec.App`, `ec.Meta` |
| Rust       | `Worker::new(client, id, queues, app)` | `ctx.app`, `ctx.context` |
| Java       | `new JoobQWorker<>(client, id, queues, app)` | `ctx.app()`, `ctx.context()` |
| PHP        | `new JoobQWorker($client, $id, $queues, $app)` | `$ctx->app`, `$ctx->context` |
| .NET       | `new JoobQWorker<TApp>(client, id, queues, app)` | `ctx.App`, `ctx.Context` |

`context` is the request context the producer attached (`tenant_id`, `request_id`, `traceparent`, ...). Work a handler
starts through its context (`ctx.enqueue*`, `ctx.start*`) carries that context on.

## Jobs

- **Define** a job with its name, queue, retries and sealed fields once; enqueueing it sends all of them.
- **Enqueue** now or later: `delay_ms` > 0 parks the job in JoobQ's delayed set. The gateway promotes due jobs itself, so
  a deployment without a Crystal `--worker` process still runs them.
- **Sealed fields** (`encrypt_fields`) are sealed by the gateway with `JOOBQUI_PAYLOAD_KEYS` before the job is stored and
  opened again when it is leased. The handler sees plain values; Redis never holds them.
- **Outcome:** a returned value completes the job. An exception is reported with `fail`: retried while retries remain,
  otherwise it goes to the dead letter queue. A non-retryable error (`NonRetryableError`, `NonRetryableException`,
  `joobq.NewNonRetryableError`, `Error::NonRetryable`) goes to the dead letter queue at once.

## Workflows

A workflow is code: a blueprint of nodes the worker runs in order, each recorded as a checkpoint. Node kinds:

| Node | Behaviour |
|------|-----------|
| `step(name, activity, input:, retry:, compensate:)` | Runs the activity with its resolved input. `retry` re-runs it in the worker (attempts, initial delay, backoff, maximum). |
| `wait_for(name, signal:, timeout_ms:)` | Durable wait for a signal (below). Its output is the signal's payload. |
| `timer(name, for_ms:)` | Durable wait for a time (below). Its output is `{"timer": name, "fired_at": ms}`. |
| `parallel { ... }` | Runs the children (concurrently where the language allows); its output is `{child: output}`. |
| `sequence { ... }` | Runs the children in order; its output is `{child: output}`. |
| `query(name, ref)` | Declares a query (kept in the blueprint; not served by the gateway yet). |

- **References** resolve against the workflow input and the checkpoints: `input()`, `input("k")`, `output("step")`,
  `output("step", "k")`, `ref("steps.a.output.k")`. A reference to an unknown or later step is an error when the blueprint
  is built.
- **Checkpoints:** a node whose name is in `task.checkpoints` is not run again; its recorded output is used. After each
  node the worker sends the new checkpoint with the lease heartbeat, so a run taken over by another worker (lease expired,
  worker killed) resumes after the last finished node.
- **Compensation:** when a node fails, the compensations of the finished steps run in reverse order, each recorded as the
  checkpoint `compensate:<step>`; the input defaults to the step's output, or is the `compensate` input reference. Then the
  task fails and the run is `failed`.
- **Output:** the output of the last top-level node.

### Durable waits

A worker never holds a lease while a run waits:

1. The worker reaches a `wait_for` or `timer` without a checkpoint and completes the task with
   `suspend: {step_id, kind: "signal", signal, timeout_ms}` or `suspend: {step_id, kind: "timer", duration_ms}`.
   The answer's status is `waiting`.
2. The gateway records the step (`signal` steps show as waiting for their signal in the console) and keeps the task.
3. A signal sent to the run (`POST /sdk/workflows/:id/signal` or the console) completes the step with its payload; a
   signal sent before the wait is kept by the engine and consumed when the wait starts. A timer completes at its deadline.
4. The gateway queues the workflow task again; a worker resumes it from its checkpoints.
5. A signal wait whose `timeout_ms` passes fails the step (`SignalTimeout`) and the task is queued with the step in
   `task.timed_out`: the worker raises a non-retryable `SignalTimeout` there, so compensation runs and the run fails, as
   in Crystal.

`joobqui.sdk.execute` is reserved (the stand-in step's signal): sending it is refused with 422.

## Worker loop

- `start`/`run` registers the worker (language, version, queues, concurrency, service, team), then polls with a long poll
  (`timeout_ms` 5000) for at most as many tasks as it has free slots, and runs up to `concurrency` tasks at once.
- It registers again every 10 seconds (its heartbeat in the Workers page) and heartbeats each task it runs every third of
  the lease (`lease_ttl_ms`, 30 s by default). A lease that is not renewed expires: the gateway queues the task again
  (attempt + 1, one retry used; a job with none left goes to the dead letter queue as `LeaseExpired`).
- When the gateway cannot be reached or answers 5xx, it waits 250 ms, doubling up to 5 s, and goes on.
- **Shutdown:** SIGTERM or SIGINT (or `stop()`) stops polling, lets the tasks it runs finish (30 s by default), then
  deregisters. A task it gives up on is left to its lease.
- PHP runs one task at a time (no threads); the other SDKs run `concurrency` tasks concurrently.

## Error reports

`POST /sdk/tasks/:token/fail` carries `error_class`, `error_message`, `retryable`, `sdk_language`, `stack_frames`
(`[{file, line, function}]`, innermost first as the language prints them) and `raw_stacktrace` (the language's own text).
The DLQ view (`frontend/utils/stack-trace.ts`) shows them as `type`, `message`, frames and the raw trace.
