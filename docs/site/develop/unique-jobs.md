# Unique jobs

A job enqueued with a `unique_key` takes a lock on `(queue, unique_key)`. While the lock is held, an identical enqueue
answers `status: "deduplicated"` with the jid of the job that holds it, and the duplicate is dropped. `unique_mode` says
when the lock frees.

<ProNote feature="The release modes until_executing and until_executed" />

## Modes

| `unique_mode` | Edition | The lock frees |
|---|---|---|
| `while_locked` (default) | Core | when `unique_ttl_ms` passes (default 1 hour, clamped to 1 s .. 7 days) |
| `until_executing` | Pro | the moment a worker claims the job, so an identical job may be enqueued while this one runs |
| `until_executed` | Pro | when the job **completes successfully**. A job that fails for good (dead letter) does not free it: the lock then lives until its TTL |

Every mode keeps the TTL as an upper bound. Only the job that holds the lock frees it (the release checks its jid), so a
later job that took the lock after the TTL is not affected.

## Core: while_locked

The second enqueue below reuses the key within its TTL and is deduplicated:

<!--@include: ../snippets/job-options.md-->

## Pro: until_executed

Both enqueues happen while the first job is still pending or running, so the second is deduplicated; once the first has
completed, the same key is accepted again.

<!--@include: ../snippets/job-unique-mode.md-->

## Without a Pro key

An enqueue with a `unique_key` and `unique_mode` `until_executing` or `until_executed` answers `402 pro_required` and
stores nothing; in a batch (`POST /sdk/jobs/batch`) one such job refuses the whole batch. Any other `unique_mode` value is
`422 invalid_request`. A `unique_mode` without a `unique_key` does nothing and is not gated.

## Gotchas

- The key is per queue: the same `unique_key` on two queues is two locks.
- `deduplicated` is not an error: check `status` if your producer must know.
- Delivery is at least once. A unique key stops a duplicate **enqueue**; it does not stop a job from running twice after a
  worker crash.
- Crystal: JoobQ Pro's own unique jobs (`JoobQPro::UniquenessMode` `UntilExecuting`, `UntilExecuted`, `WhileLocked`) are a
  library feature with their own API, not this gateway option.
