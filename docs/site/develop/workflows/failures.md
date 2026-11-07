# Retries, timeouts, heartbeats

<ProNote feature="Step options" />

The engine enforces these options; they are part of the blueprint.

| Option | On | Meaning |
|---|---|---|
| `retry` (attempts, initial delay, backoff, maximum) | step | The engine retries a failed attempt by this policy |
| `retry.non_retryable: [type, ...]` | step | Error types that end the step at once (below) |
| `timeout_ms` | step | How long one attempt may run (default 24 h); a timed-out attempt is retried by the policy |
| `heartbeat_ms` (at least 1000) | step | How long the handler may go without calling `ctx.heartbeat()` |
| `schedule_to_start_ms` (at least 1000) | step | How long the step may wait for a worker to take it |
| blueprint `timeout_ms` | workflow | The whole run's deadline: the run ends `timed_out`. None by default |

## Retries

<!--@include: ../../snippets/wf-retry.md-->

## Non-retryable errors

A step whose error type is in `non_retryable` fails at once, whatever attempts are left. The type is matched exactly
against the `error_class` the worker reports: the simple class name in Python, Java and .NET; `error.class.name` in Ruby and
`get_class` in PHP (with their module or namespace, for example `Billing::CardDeclined`, `App\CardDeclined`); `err.name` in
TypeScript (set `this.name` in the error's constructor); the type's name in Go (pointers removed, no package); the error's
`class` in Rust (`Error::with_class`). Raising the SDK's own non-retryable error (`NonRetryableError`, ...) also ends the step
(`retryable: false`).

<!--@include: ../../snippets/wf-non-retryable-error.md-->

<!--@include: ../../snippets/wf-non-retryable.md-->

## Heartbeats

With `heartbeat_ms`, the task carries `heartbeat_ms` and `ctx.heartbeat()` also sends `POST /sdk/tasks/:token/heartbeat`
(at most every third of it). **Only that call is a heartbeat to the engine**: the worker's own lease renewals
(`POST /sdk/tasks/heartbeat`) are not, so a handler that hangs in a live worker is timed out.

<!--@include: ../../snippets/wf-heartbeat.md-->

The handler: attempt 1 never beats and is timed out, attempt 2 beats and finishes.

<!--@include: ../../snippets/wf-heartbeat-activity.md-->

Every worker of a task queue whose blueprints use `heartbeat_ms` must run an SDK that beats: an older worker ignores the
task's `heartbeat_ms`, never beats, and its steps are timed out.

## Workflow timeout

<!--@include: ../../snippets/wf-timeout.md-->

The run above ends `timed_out` after 1.5 s while its only step sleeps for 4 s.
