# Batch enqueue and batches

Two different things share the word:

| | Batch enqueue | Batches |
|---|---|---|
| Edition | Core | Pro |
| What it is | One call that stores up to 500 jobs | A group of jobs with callbacks when the group finishes |
| Where | All 9 SDKs (`enqueue_many`), `POST /api/v1/sdk/jobs/batch` | All 9 SDKs (`create_batch`), `POST /api/v1/sdk/batches`; Crystal (`JoobQPro::Batch`) |

## Batch enqueue (Core)

`enqueue_many` (`enqueueMany`, `EnqueueMany`, `EnqueueManyAsync`) sends jobs with `POST /sdk/jobs/batch`
`{jobs: [...]}`, each what `POST /sdk/jobs` takes, 1 to 500 per call (the Python client splits longer lists into calls of
500). Each job is stored as a single enqueue would store it (sealed fields sealed, a delay parks it, a held `unique_key`
answers `deduplicated`), in one pipeline, with **one** audit row (`sdk.job.enqueue_batch`).

- The answer is `201 {jobs: [{jid, queue, status}]}`, one per job, in order.
- **All or nothing on validation**: one invalid job refuses the whole batch with `422` naming it (`jobs[3]: ...`), and no
  job is stored. So does one job that needs Pro (a unique release mode) on a deployment without a key (`402`).

## Batches with completion callbacks (Pro) {#pro-batches}

<ProNote feature="Batches" />

A Pro batch groups jobs and enqueues **callback jobs** when the group reaches a point. One call creates, fills and seals
it: `create_batch(jobs, on_complete=, on_success=, on_failure=, description=)` (`createBatch`, `CreateBatch`,
`CreateBatchAsync`) sends `POST /api/v1/sdk/batches` with 1 to 1000 members, each what `POST /sdk/jobs` takes, and the
callbacks, each a job of the same shape. The answer is `201 {batch_id, total, jobs: [{jid, queue, status}]}`.

| Callback | Enqueued when |
|---|---|
| `on_failure` | the first member is dead-lettered |
| `on_complete` | every member has completed or been dead-lettered |
| `on_success` | every member has completed and none was dead-lettered |

- Each callback is written **once**, as an ordinary job that any worker of its queue runs (and, like any job, it is
  delivered at least once: make it safe to repeat). Its payload is the
  one you gave, with `batch: {id, kind, total, succeeded, failed}` set (replacing a `batch` key of your own). Its whole
  job is built when the batch is created; the Redis script that counts the outcome making it due also pushes it onto
  its queue, in the same step, so a crash or a retried call can neither lose it nor write it twice. Its jid is `batch-`
  and a SHA-256 of the batch id and the kind.
- A member counts once, when it completes or is dead-lettered (retries used up, a non-retryable error, a lease that
  expired with no retry left, a job that expired before it ran). A retry is not an outcome.
- `get_batch(id)` (`getBatch`, `GetBatch`, `GetBatchAsync`) reads `GET /api/v1/sdk/batches/:id`: `{batch_id, description,
  status, total, pending, succeeded, failed, created_at, finished_at}`. `status` is `pending`, then `success` (no member
  dead) or `complete`. It is a read: it writes nothing. A handler has both on its context.
- A batch-level `context` is merged key by key into each member's and callback's own context, whose keys win; on a
  handler's context, the handler's request context is the base.

<!--@include: ../snippets/batch.md-->

The worker above creates a batch of three members, the third of which fails with no retry left. `conf.batchdone` runs
twice: once as `on_failure` (`failed: 1`) as soon as the third member is dead, and once as `on_complete` (`succeeded: 2,
failed: 1`), when `get_batch` already answers `complete`.

### Rules

- Validation is all or nothing: one invalid member or callback refuses the batch with `422` naming it (`jobs[2]: ...`,
  `on_failure: ...`) and nothing is stored. The record and the members are written in one Redis transaction.
- The request body is at most 256 KiB (`413 payload_too_large` above it), which can bound a batch of large payloads
  before the 1000-member limit.
- A member may not set a `unique_key` (`422 batch_member_unique`): a deduplicated member would never finish, and neither
  would its batch. Two members may not share a `jid`.
- A callback may not set `encrypt_fields` (it waits in the batch record, unsealed, until it fires), a `unique_key` or a
  `unique_mode`, a `delay_ms` or a `run_at_ms` (it runs when the batch gets there). Its `expires_ms` counts from when it
  is enqueued.
- Without a Pro key, or with one that does not cover batches, both routes answer `402 pro_required`. A batch created
  under a licence still counts its members and fires its callbacks if the licence lapses before it finishes.
- In Go, `MaxRetries: 0` is not sent (the field is `omitempty`), so the server's default of 3 applies; for a member that
  must not be retried, return `joobq.NewNonRetryableError` from its handler.

### Limits

- A batch is kept at least 30 days after its creation and after its last outcome; when a member is due later or lives
  longer, until its due time plus its lifetime plus 7 days. After that `get_batch` answers `404`, and an outcome that
  finds no batch is not counted (the gateway logs a warning with the batch id).
- A dead member that you re-drive from the console does not change a batch that already counted it. A member you delete
  from its queue in the console never reports, so its batch stays `pending`.
- If Redis is unreachable when a member ends, its outcome is not recorded and the worker's call fails, so the worker
  reports it again; the count and the callbacks happen once, on the call that reaches Redis.

### Crystal

JoobQ Pro's `JoobQPro::Batch` groups Crystal jobs and runs callback jobs when the group is done: `on_complete`,
`on_success` and `on_failure` take a `BatchCallback` class. Members are added with `add_job` inside `jobs { ... }`, which
seals the batch when the block ends; `status` answers `Pending` (not sealed yet), `Running`, then `Success` (no member
failed) or `Complete`. It needs a `Durable::Batches` service, whose construction checks the Pro licence
(`JoobQPro::LicenseError` without one). See the JoobQ Pro documentation for the full API. The SDK batches above are the
gateway's own: a Crystal batch and an SDK batch do not see each other.
