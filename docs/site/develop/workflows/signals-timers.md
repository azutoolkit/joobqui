# Signals and timers

<ProNote feature="Signals and timers" />

A worker never holds a lease while a run waits: the engine keeps the wait, and the step task comes back only when it can
go on.

## Signals

`wait_for(name, signal:, timeout_ms:)` waits durably for a signal (`timeout_ms` defaults to 600,000, ten minutes); its output is the signal's payload, so later steps
read it with `output("approval", "by")`.

<!--@include: ../../snippets/wf-signal.md-->

Send a signal from code with `signal_workflow(id, name, payload)` (`POST /api/v1/sdk/workflows/:id/signal`, answers
`{id, accepted}`), or from the console (`POST /api/v1/workflows/:id/signal`, operator). A signal sent before the run reaches
the wait is kept by the engine and consumed when the wait starts. The signal `joobqui.sdk.execute` is reserved (`422`).

When `timeout_ms` passes with no signal, the engine times the step out (the history records `StepTimedOut` with kind
`signal_wait`). In a run an SDK worker conducts itself (runs started before the engine conducted SDK workflows), the step
fails with a non-retryable `SignalTimeout` instead, so compensation runs and the run fails.

## Timers

`timer(name, for_ms:)` waits durably for a time: no worker is busy while it waits.

<!--@include: ../../snippets/wf-timer.md-->
