# Sagas and compensation

<ProNote feature="Sagas" />

A step can name a **compensation**: the handler that undoes it. When a later step fails for good, the compensations of the
steps that completed run, newest first; then the run is `failed`. A compensation's input is the step's output, unless the
compensation names an input reference of its own (below, the reservation id).

<!--@include: ../../snippets/wf-saga.md-->

Here `charge` raises a non-retryable error, so `reserve`'s compensation (`release`) runs with `reserve`'s reservation and
the run fails. The engine sends a compensation to the workers as a task of its own: `kind: "compensation"`, named
`<workflow>/<step>/compensate`.

Cancelling a run from the console (`POST /api/v1/workflows/:id/cancel`) also undoes the completed steps that can be undone;
terminating it (`.../terminate`) ends it at once. See [Operating runs](./operations.md).
