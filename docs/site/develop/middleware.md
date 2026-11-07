# Middleware and app context

## The application container and the request context

A worker is built once with your application's container (database pools, clients, configuration) and hands it to every
job, workflow step and compensation it runs. The handler also gets the request context the producer attached
(`tenant_id`, `request_id`, `traceparent`, ...). Work a handler starts through its context (`ctx.enqueue*`,
`ctx.start*`) carries that context on.

| Language | Worker option | In a handler |
|---|---|---|
| Python | `JoobQWorker(..., app_context=app)` | `ctx.app`, `ctx.context` |
| TypeScript | `new JoobQWorker({ ..., app })` | `ctx.app`, `ctx.context` |
| Ruby | `JoobQ::Worker.new(..., app: app)` | `ctx.app`, `ctx.context` |
| Go | `joobq.NewWorker(client, id, queues, app)` | `ec.App`, `ec.Meta` |
| Rust | `Worker::new(client, id, queues, app)` | `ctx.app`, `ctx.context` |
| Java | `new JoobQWorker<>(client, id, queues, app)` | `ctx.app()`, `ctx.context()` |
| PHP | `new JoobQWorker($client, $id, $queues, $app)` | `$ctx->app`, `$ctx->context` |
| .NET | `new JoobQWorker<TApp>(client, id, queues, app)` | `ctx.App`, `ctx.Context` |

A Crystal application holds its container where its classes reach it: JoobQ builds jobs and activities itself, so there is
no `ctx.app`. PHP forks its worker processes: each has its own copy of the app (`appFactory` builds one per process).

<!--@include: ../snippets/job-define.md-->

## Worker middleware

`worker.use(mw)` (`use_middleware` in Rust, where `use` is a keyword) adds a middleware and returns the worker, so calls
chain. A middleware is `mw(ctx, next)`:

- the first one registered is the **outermost**; the task's handler is the innermost call;
- it wraps **one task**: a job, or a whole workflow task the worker conducts itself (once per lease, so once per resume);
  the steps inside such a task are not wrapped one by one. When the engine conducts the run, each step arrives as a task
  of its own (`kind: "activity"`); the contract does not yet say whether middleware wraps those, so do not rely on it;
- it may run code around `next`, change the output `next` returns, or not call `next` at all: what it returns is
  acknowledged as the task's output;
- it may catch the handler's errors, but must let the SDK's durable-wait suspension through (`WorkflowSuspended`, or the
  error of class `WorkflowSuspended` in Rust): swallowing it acknowledges a waiting run as complete.

<!--@include: ../snippets/middleware.md-->

`script/sdk-conformance` (`worker_middleware`) checks the order (`m1`, `m2`, handler), the output wrapping and the
short-circuit. JoobQ Core's own middleware for Crystal jobs (`JoobQ::Middleware`: `matches?` and `call`) is a different
contract: it wraps each job and returns no output.
