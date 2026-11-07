# Conditions, child workflows and continue-as-new

<ProNote feature="Workflows" />

These constructs are conducted by the engine (the default, `JOOBQUI_WORKFLOW_ENGINE` on). With the engine off the
worker conducts runs itself and cannot honour them, so a blueprint that uses them is refused with 422.

## Conditional steps: `only_if`

`only_if` takes a reference. The node (a step, a wait, a timer or a child) runs only when the reference is truthy
(not null, `false` or `""`); otherwise it is `skipped`, and later references to its output read null. The reference may
only read steps that run before the node (its dependencies, through order or `after:`): a parallel sibling or a later
step is refused with 422, since it would not have run yet when the engine decides.

<!--@include: ../../snippets/wf-only-if.md-->

`check` returns `{"go": false, "yes": true}`: `skipped` is skipped and `ran` runs.

## Child workflows: `child`

A `child` node starts another registered workflow (an SDK or a Crystal one) and waits for it. Its output is the child
run's output; if the child fails, the node fails. Its `input` is resolved by the engine, not by your code, so it holds
only references: a `${...}` reference, or objects and lists of them. A literal value is refused (compute a constant in a
step and refer to its output). Without `input` the child gets the parent run's input. The child's steps see the
parent's `ctx.context`.

<!--@include: ../../snippets/wf-child.md-->

The child here is the `conf-steps` workflow with `x = 5`; the `kid` node's output is the child run's output (each of
its steps' outputs by name).

::: warning Not retried, no own deadline
The engine does not retry or time out a child node, so `retry` and `timeout_ms` on a child are refused (422). Give the
child workflow's own steps a retry policy, and the child workflow a `timeout_ms`.
:::

The child workflow must be registered (its worker started) before a run reaches the `child` node: an unknown child
workflow makes the engine quarantine the parent run.

## Continue-as-new

`continue_as_new` closes a run as `continued_as_new` when it ends (and `only_if`, if given, is truthy) and starts a fresh
run of the same workflow with `input` (the same input by default). It keeps the history of a workflow that loops for a
long time small. `max_runs` limits the length of the chain; `max_events` continues a run once its history reaches that
many events (then `input` may only use `${input...}`, since later steps may not have run). The next runs keep the first
run's `ctx.context`. A run's `continued_to` names its successor.

<!--@include: ../../snippets/wf-continue-as-new.md-->

`count` adds one to `n` while `n < 3`: three runs, the last one completes with `n = 3`.

```mermaid
flowchart LR
  r1["Run 1<br/>input n = 0<br/>count: n = 1, more"] -- "continued_as_new<br/>input n = 1" --> r2["Run 2<br/>input n = 1<br/>count: n = 2, more"]
  r2 -- "continued_as_new<br/>input n = 2" --> r3["Run 3<br/>input n = 2<br/>count: n = 3"]
  r3 --> done(["completed<br/>n = 3"])
```

<p class="diagram-caption">The chain the conformance worker's <code>loop</code> workflow makes. Each finished run's
<code>continued_to</code> names the next one; <code>workflow_result</code> answers for the run at the end of the chain
(<a href="./queries.html">Queries and client reads</a>).</p>
