# Middleware and request context

## Your application and the request context

A worker runs inside your application. Boot the application as it boots for a web request (configuration, database
pools, clients), then start the worker in a process of its own, headless, the way Sidekiq runs a Rails app in worker
mode. Handlers use your application's own singletons and dependency injection: no SDK hands them an application object.

A handler also gets the request context the producer attached (`tenant_id`, `request_id`, `traceparent`, ...), the
counterpart of Rails' `CurrentAttributes`, which Sidekiq can carry with a job (opt-in in Sidekiq 7). Look up
what differs per tenant from it, in a middleware or the handler. Work a handler starts through its context
(`ctx.enqueue*`, `ctx.start*`, `ctx.create_batch`) carries that context on. [Request context](./request-context.md) says
how to attach it, how it merges and travels, and what it must not hold.

| Language | Start a worker | Request context in a handler |
|---|---|---|
| Python | `JoobQWorker(client, id, queues).start()` | `ctx.context` |
| TypeScript | `new JoobQWorker(client, { workerId, taskQueues }).start()` | `ctx.context` |
| Ruby | `JoobQ::Worker.new(client:, worker_id:, task_queues:).start` | `ctx.context` |
| Go | `joobq.NewWorker(client, id, queues).Run(ctx)` | `ec.Meta` |
| Rust | `Worker::new(client, id, queues).run()` | `ctx.context` |
| Java | `new JoobQWorker(client, id, queues).run()` | `ctx.context()` |
| PHP | `(new JoobQWorker($client, $id, $queues))->run()` | `$ctx->context` |
| .NET | `await new JoobQWorker(client, id, queues).RunAsync()` | `ctx.Context` |
| Elixir | `{JoobQ, url: url, token: token, queues: queues, workers: [MyJob]}` in a supervision tree | `job.context` |

A Crystal application works the same way: JoobQ builds jobs and activities itself, and they reach the application where
its classes live. PHP forks its worker processes whenever ext-pcntl and ext-posix are loaded, each a copy of the booted
application made at the fork: open connections lazily or in `onProcessStart: fn () => ...`, which each process calls once
before it takes tasks (without those extensions the worker runs in one process and does not call it). A process whose
hook throws logs the error and ends without a task; after 5 in a row the worker stops with an exception.

<!--@include: ../snippets/job-define.md-->

## Worker middleware

`worker.use(mw)` (`use_middleware` in Rust, where `use` is a keyword) adds a middleware and returns the worker, so calls
chain. A middleware is `mw(ctx, next)`:

- the first one registered is the **outermost**; the task's handler is the innermost call;
- it wraps **one task**: a job, or one workflow step (`kind` `activity`, `compensation` or `update`): the engine conducts
  the run and sends each step as a task of its own;
- it may run code around `next`, change the output `next` returns, or not call `next` at all: what it returns is
  acknowledged as the task's output;
- it may catch the handler's errors, and what it returns then is acknowledged as the output.

<!--@include: ../snippets/middleware.md-->

Every SDK is tested for the order (`m1`, `m2`, handler), the output wrapping and the short-circuit. JoobQ Core's own middleware for Crystal jobs (`JoobQ::Middleware`: `matches?` and `call`) is a different
contract: it wraps each job and returns no output.
