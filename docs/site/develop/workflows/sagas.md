# Sagas and compensation

<ProNote feature="Sagas" />

A step can name a **compensation**: the handler that undoes it. When a later step fails for good, the compensations of the
steps that completed run, newest first; then the run is `failed`. A compensation's input is the step's output, unless the
compensation names an input reference of its own (below, the reservation id).

<!--@include: ../../snippets/wf-saga.md-->

```mermaid
sequenceDiagram
  autonumber
  participant E as Engine
  participant W as SDK worker
  E->>W: activity saga/reserve
  W-->>E: completed {reservation}
  E->>W: activity saga/charge
  W-->>E: failed: NonRetryableError
  Note over E: charge failed for good: compensate the completed steps, newest first
  E->>W: compensation saga/reserve/compensate (input: the reservation)
  W-->>E: completed
  Note over E: the run is failed
```

Here `charge` raises a non-retryable error, so `reserve`'s compensation (`release`) runs with `reserve`'s reservation and
the run fails. The engine sends a compensation to the workers as a task of its own: `kind: "compensation"`, named
`<workflow>/<step>/compensate`.

Cancelling a run from the console (`POST /api/v1/workflows/:id/cancel`) also undoes the completed steps that can be undone;
terminating it (`.../terminate`) ends it at once. See [Operating runs](./operations.md).

## Compensating waits, timers and children

A wait (`wait_for`), a timer or a child node can name a compensation too, written as on a step; its input defaults to
the node's own output (the signal's payload, the timer's output, the child run's output). It runs with the others, newest
first, when the run fails after the node completed. A skipped node (`only_if`) is not compensated. With the engine off a
compensation on a wait or a timer is refused (422).

<!--@include: ../../snippets/wf-wait-compensation.md-->

The timer `hold` completes, then `charge` fails for good: `hold`'s compensation runs and the run is `failed`.
