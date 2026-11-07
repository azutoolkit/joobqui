# Scopes, updates and change gates

<ProNote feature="Workflows" />

These constructs are conducted by the engine (the default, `JOOBQUI_WORKFLOW_ENGINE` on). With the engine off the
worker conducts runs itself and cannot honour them, so a blueprint that uses them is refused with 422.

## Cancellation scopes: `scope`

A `scope` is a group of steps that can be cancelled as a unit while the rest of the run goes on. Its children run in
sequence (they may be `parallel` or `sequence` groups); scopes do not nest. A scope is cancelled from the console or
the API (`POST /api/v1/workflows/:id/scopes/:scope/cancel`, operator; `404` for an unknown scope, `409` when there is
nothing left to cancel), or by its own `timeout_ms` (at most a year), counted from the moment its first step starts.
Then, in order:

1. its steps that have not started, its timers, its signal waits and its child workflows are cancelled at once (a child
   run is asked to cancel): they read `cancelled`, with a null output;
2. its steps that are already running are waited for, and keep their own outcome. In them `ctx.heartbeat()` answers
   true, so a long step can stop early and return. That needs the step's `heartbeat_ms`: without it `ctx.heartbeat()`
   tells the server nothing, the step runs to its own end (up to its `timeout_ms`, a day by default) and the scope is
   cancelled only then. A failure of a step of a cancelled scope no longer fails the workflow;
3. its completed steps that have a `compensate` are compensated, newest first;
4. the steps after the scope go on: a cancelled step counts as finished.

<!--@include: ../../snippets/wf-scope.md-->

<!--@include: ../../snippets/wf-scope-activity.md-->

Cancelling `optional` while `long` runs makes `ctx.heartbeat()` answer true: `long` returns `{"stopped": true}` and
ends `completed`, then `after` runs.

### Cleanup that must run: `non_cancellable`

A `non_cancellable` scope is shielded: when the workflow is cancelled, times out or fails, its steps that have not run
are still scheduled and finish before the completed steps are compensated. A failed shielded step does not change how
the run ends. Its dependencies on steps outside it are abandoned while the workflow unwinds (they do not hold it back),
so a cleanup step that reads such a step's output may read null; it also waits until the run's other running steps have
stopped. A shielded scope cannot have a `timeout_ms` (bound its steps' own `timeout_ms` instead), and cancelling it
is refused (`422 scope_not_cancellable`). In `shield` above, `charge` fails, and `tidy` in the `cleanup` scope still
runs.

`after`, `only_if`, `compensate` and `gate` go on the scope's steps, not on the scope itself (422).

## Update handlers: `update`

An update is a request sent to a running workflow that the workflow answers: a signal with a reply. Declare a handler
on the workflow; send updates with `update_workflow` from the SDK client (`POST /api/v1/sdk/workflows/:id/updates`) or
from the console (`POST /api/v1/workflows/:id/updates/:name`).

- `validate` (a reference) must be truthy, or the update is `rejected` with `reason: "validation_failed"` and the
  handler's `message`. Truthy is the engine's rule: `null`, `false` and `""` are falsy, anything else (also `0`, `[]`
  and `{}`) is truthy. Other rejections: `unknown_update` (the workflow declares no such update; this is a `rejected`
  outcome, not a 404), `workflow_closed`, `workflow_unwinding` (the run is being cancelled or compensated).
- With a **handler**, the engine runs it as a step of the run (the activity `<workflow>/@update/<name>`, on the
  blueprint's task queue). Its payload is `input`, by default the update's input; its return value is the update's
  result. It is not retried, and it may take `timeout_ms` (30 s by default).
- Without a handler, `result` (a template of references, by default the update's input) is the result, resolved by the
  engine. `result` with a handler, `input` or `timeout_ms` without one, and `message` without `validate` are refused
  (422): they would do nothing.
- `validate`, `input` and `result` may read the run (`${input...}`, `${steps.<step>.output...}`, another update's
  outcome with `${updates.<name>...}`) and the update itself: `${update.input...}`, `${update.name}`, `${update.id}`.
  Each SDK has a helper for the update's input: `update_input()` in Python, Ruby and Rust, `updateInput()` in
  TypeScript, `UpdateInput()` in Go, `DSL.updateInput()` in Java, `DSL::updateInput()` in PHP, `Dsl.UpdateInput()` in
  .NET; Crystal writes `ref("update.input")`. They carry references only; `message` is text stored in the blueprint, so
  never put runtime data in it.

<!--@include: ../../snippets/wf-update.md-->

<!--@include: ../../snippets/wf-update-handler.md-->

Sending an update from the SDK client:

<!--@include: ../../snippets/wf-update-client.md-->

The answer is the outcome, `{update_id, name, status, result, error, reason, message}`: 200 with `status` completed,
rejected or failed, or 202 with `status: "accepted"` when the handler did not answer within `wait_ms` (100 to 30000 ms,
10000 by default). Send it again with the same `update_id` (1 to 64 letters, digits, `_` or `-`) to wait for the same
update: a reused id answers the first outcome, so an update is applied once however often it is sent. Without one the
server makes an id, and a retry is a new update.

Update, scope and change names are letters, digits, `_` and `-` (stricter than step names); a workflow has at most 50
changes and 50 updates.

## Change gates: `change` and `gate`

A `change` declares a point where the workflow's code changed (`min` defaults to 0, `max` to 1), and a `gate` on a node
(`{change, min?, max?}`, open ended where a bound is absent; give at least one) puts the node on one side of it:

- a run's version of a change is fixed the first time it reaches a gated node, and recorded in its history. A new run
  takes the change's `max`. Only a run replayed onto the definition after it had already gone past that point gets 0
  (the path from before the change), and only when the change's `min` is 0;
- a gated node runs only when that version is within the gate's bounds, and is `skipped` (reason `version`) otherwise.

A gate on an undeclared change, or one that admits neither `max` nor (with `min` 0) version 0, is refused (422): it
would skip the node in every run.

<!--@include: ../../snippets/wf-change-gate.md-->

`fmt` has `max: 2`, so every new run takes version 2: `new_way` (from version 2) runs and `old_way` (up to version 1)
is skipped. `old_way` is the code from before the change, kept for runs that replay past it.

Each blueprint version is a definition of its own, and a run stays on the version it started on: runs started before
you added the change keep the definition they started with, so they are not affected by the gate or by a new `min`.
