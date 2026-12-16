# Jobs

A job is a named handler on a queue. Define it once with its name, queue, retries and sealed fields; enqueueing it sends
all of them. A returned value completes the job; an exception fails it.

## Define a job

The handler receives the payload and a context: `ctx.context` is the request context the producer attached
([Request context](./request-context.md)). The worker runs inside your booted application, so the handler uses the
application's own dependencies (see [Middleware and request context](./middleware.md)).

<!--@include: ../snippets/job-define.md-->

## Retries and the dead letter queue

A failed job is retried while it has retries left (`max_retries`, 3 by default, 0 to 100), after the gateway's
exponential backoff (2^attempt seconds, capped at an hour, the same delay every time); then it goes to the
[dead letter queue](./dead-letters.md). (Crystal jobs run by JoobQ itself wait a random time up to that delay.) A
**non-retryable** error goes to the dead letter queue at once: `NonRetryableError` (Python, TypeScript),
`JoobQ::NonRetryableError` (Ruby, Crystal), `joobq.NewNonRetryableError` (Go), `Error::non_retryable` (Rust),
`NonRetryableException` (Java, PHP, .NET).

<!--@include: ../snippets/job-retry.md-->

The life of an SDK job on the gateway:

```mermaid
stateDiagram-v2
  [*] --> Queued: enqueue
  [*] --> Delayed: delay_ms or run_at_ms
  Delayed --> Queued: due, promoted by the gateway's sweeper
  Queued --> Leased: a poll claims it (a lease)
  Leased --> Completed: ack complete
  Leased --> Delayed: fail, retryable, retries left (backoff 2^attempt s, at most 1 h)
  Leased --> Dead: fail non-retryable, or no retry left
  Leased --> Queued: lease expired, one retry used (LeaseExpired)
  Leased --> Dead: lease expired, no retry left
  Dead --> Queued: re-driven from the console
  Completed --> [*]
```

<p class="diagram-caption">Queued is the queue's Redis list, Delayed JoobQ's delayed set, Dead the dead letter queue. A
lease is renewed by the worker's heartbeats; delivery is at least once.</p>

## Enqueue later

`delay_ms` (0 to 86,400,000, a day) parks the job in JoobQ's delayed set. The gateway promotes due jobs itself, so a
deployment without a Crystal `--worker` process still runs them.

<!--@include: ../snippets/job-delay.md-->

`run_at_ms` schedules the job for an absolute time (Unix epoch milliseconds). It wins over `delay_ms`; a time at or before
now runs at once, and it is clamped to at most a year out.

<!--@include: ../snippets/job-run-at.md-->

<Screenshot name="jobs" alt="The console's Jobs page on the Delayed tab: job ids, queues, retries and when each delayed job runs." caption="The console's Jobs page: waiting, delayed, retrying and processing jobs per queue (mock data)." />

## Enqueue options

| Field (wire name) | Default | What it does |
|---|---|---|
| `queue`, `job_type` | (required) | Where the job goes and which handler runs it (1 to 128 and 1 to 200 characters) |
| `payload` | `{}` | The job's input |
| `context` | `{}` | Request context handed to the handler (`ctx.context`); [Request context](./request-context.md) |
| `jid` | a random UUID | The job's id; the answer carries it |
| `max_retries` | 3 | 0 to 100 |
| `delay_ms` | 0 | 0 to 86,400,000 |
| `run_at_ms` | none | Absolute time; wins over `delay_ms` |
| `expires_ms` | JoobQ's configured `expires` | The job's lifetime from when it is due, after its delay or at `run_at_ms` (1 s to a year), stored on the job as `expires` |
| `timeout_ms` | none | A per-run deadline (1 ms to a day), from the moment a worker claims the job |
| `encrypt_fields` | `[]` | Payload fields sealed with `JOOBQUI_PAYLOAD_KEYS` ([Payload encryption](./encryption.md)) |
| `unique_key`, `unique_ttl_ms`, `unique_mode` | none, 1 h, `while_locked` | [Unique jobs](./unique-jobs.md) |

A job can also be enqueued by its queue and type without its definition: `enqueue_job(queue, job_type, payload, ...)`
in Python (`enqueueJob`, `EnqueueJob`, ... in the others), from a client or from a handler's context, as some of the unique-jobs samples do.

The SDKs name the options after their language: `run_at_ms` (Python, Ruby, Rust, PHP), `runAtMs` (TypeScript, Java),
`RunAtMs` (Go, .NET), and so on. The answer is `201 {jid, queue, status}` with `status` `enqueued`, `scheduled` (delayed)
or `deduplicated`.

<!--@include: ../snippets/job-options.md-->

### What `expires_ms` and `timeout_ms` do

The gateway enforces both, as JoobQ's Timeout middleware does for a Crystal worker:

- **`expires_ms`:** counted from when the job is due, so a delayed or scheduled job is not expired before it could run.
  A job still waiting when it expires is not handed to a worker. It goes to the dead letter queue with the error type
  `JobExpired` (its uniqueness lock, if any, is freed), and the poll takes the next job.
- **`timeout_ms`:** counted from the moment a worker claims the job. The lease ends at that deadline at the latest:
  renewals do not extend it further. Within a second or so of the deadline (the gateway's sweep) the run fails with
  the error type `JobTimeout`. That spends a retry like any other failure: the job runs again while retries remain, else
  it is dead-lettered. A `complete` that arrives later answers 404.

A handler is not interrupted: it runs on, but its result is no longer accepted. A renewal made after the deadline, if
the lease still exists, answers `cancel_requested: true`.

## Batch enqueue and enqueueing without waiting

`enqueue_many` (`enqueueMany`, `EnqueueMany`, `EnqueueManyAsync`) sends up to 500 jobs in one `POST /sdk/jobs/batch`: see
[Batch enqueue and batches](./batches.md). `enqueue` answers once the job is stored; `enqueue_async` (`enqueueAsync`,
`EnqueueAsync`) does not make the caller wait (a future, a channel or a thread) in Python, Ruby, Go, Rust and Java.
TypeScript's and .NET's `enqueue` are asynchronous already; PHP has none.

## Which library

Everything on this page is in JoobQ. For Crystal applications, the release modes of unique jobs (`until_executing`,
`until_executed`) and [rate limiting](./rate-limiting.md) are in the JoobQ Pro shard. Both are free and need no key.
