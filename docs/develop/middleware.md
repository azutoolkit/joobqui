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

<!-- snippet:job-define -->
::: code-group

```crystal [Crystal]
struct ConfJob
  include JoobQ::Job

  @queue = QUEUE
  @retries = 3
  @max_retries = 3
  @expires = 1.day.from_now.to_unix_ms
```

```python [Python]
@job("conf.context", queue=QUEUE)
def context_job(payload, ctx):
    report(ctx, "context", payload, tenant=ctx.context.get("tenant_id"), x=payload.get("x"))
```

```ts [TypeScript]
defineJob({ name: 'conf.context', queue: QUEUE, perform: async (p, ctx) =>
  report(ctx, 'context', p, { tenant: ctx.context.tenant_id, x: p.x }) }),
```

```ruby [Ruby]
class ContextJob
  include JoobQ::Job
  job_name "conf.context"
  queue QUEUE
  def self.perform(p, ctx) = report(ctx, "context", p, tenant: ctx.context["tenant_id"], x: p["x"])
end
```

```go [Go]
joobq.DefineJob("conf.context", opts, func(p map[string]any, ec *EC) (any, error) {
	return report(ec, "context", p, map[string]any{"tenant": ec.Meta["tenant_id"], "x": p["x"]})
}),
```

```rust [Rust]
JobDef::new("conf.context", queue.clone(), |p: Value, ctx: &Ctx| {
    report(ctx, "context", &p, json!({"tenant": ctx.context.get("tenant_id"), "x": p["x"]}))
}),
```

```java [Java]
JobDefinition.of("conf.context", QUEUE, 3, (p, ctx) ->
    report(ctx, "context", p, map("tenant", ctx.context().get("tenant_id"), "x", m(p).get("x")))),
```

```php [PHP]
final class ContextJob extends ConfJob
{
    public static function jobName(): string { return 'conf.context'; }
    public static function perform(array $p, ExecutionContext $ctx): mixed
    {
        return report($ctx, 'context', $p, ['tenant' => $ctx->context['tenant_id'] ?? null, 'x' => $p['x'] ?? null]);
    }
}
```

```csharp [.NET]
JobDefinition.Define("conf.context", Queue, 3, (p, ctx) =>
    Report(ctx, "context", p, new() { ["tenant"] = ctx.Context.GetValueOrDefault("tenant_id")?.GetValue<string>(), ["x"] = Num(p?["x"]) })),
```

```elixir [Elixir]
defmodule Conformance.ContextJob do
  use JoobQ.Worker, queue: "conf", job_type: "conf.context"

  @impl JoobQ.Worker
  def perform(job) do
    Conformance.report("context", job.payload, %{tenant: job.context["tenant_id"], x: job.payload["x"]})
  end
end
```

:::

*Tested against a real server in every language shown.*
<!-- /snippet -->

## Worker middleware

`worker.use(mw)` (`use_middleware` in Rust, where `use` is a keyword) adds a middleware and returns the worker, so calls
chain. A middleware is `mw(ctx, next)`:

- the first one registered is the **outermost**; the task's handler is the innermost call;
- it wraps **one task**: a job, or one workflow step (`kind` `activity`, `compensation` or `update`): the engine conducts
  the run and sends each step as a task of its own;
- it may run code around `next`, change the output `next` returns, or not call `next` at all: what it returns is
  acknowledged as the task's output;
- it may catch the handler's errors, and what it returns then is acknowledged as the output.

<!-- snippet:middleware -->
::: code-group

```python [Python]
def m1(ctx, nxt):
    """Outer middleware: runs first, reports what ran inside it and the output it got back."""
    if ctx.task.name not in MW_TASKS:
        return nxt()
    trace(ctx.task.id, "m1")
    out = nxt()
    report(ctx, "mw", ctx.task.payload, trace=traced(ctx.task.id), output=out)
    return out


def m2(ctx, nxt):
    """Inner middleware: wraps conf.mw's output; short-circuits conf.mw_skip without calling next."""
    if ctx.task.name not in MW_TASKS:
        return nxt()
    trace(ctx.task.id, "m2")
    if ctx.task.name == "conf.mw_skip":
        return {"skipped": True}
    return {"wrapped": nxt()}
```

```ts [TypeScript]
// Outer middleware: runs first, reports what ran inside it and the output it got back.
const m1: TaskMiddleware = async (ctx, next) => {
  if (!MW_TASKS.includes(ctx.task.name)) return next()
  trace(ctx.task.id, 'm1')
  const out = await next()
  await report(ctx, 'mw', ctx.task.payload, { trace: traceOf(ctx.task.id), output: out })
  return out
}
// Inner middleware: wraps conf.mw's output; short-circuits conf.mw_skip without calling next.
const m2: TaskMiddleware = async (ctx, next) => {
  if (!MW_TASKS.includes(ctx.task.name)) return next()
  trace(ctx.task.id, 'm2')
  if (ctx.task.name === 'conf.mw_skip') return { skipped: true }
  return { wrapped: await next() }
}
```

```ruby [Ruby]
# Outer middleware: runs first, reports what ran inside it and the output it got back.
M1 = lambda do |ctx, nxt|
  next nxt.call unless MW_TASKS.include?(ctx.task["name"])

  Traces.add(ctx.task["id"], "m1")
  out = nxt.call
  report(ctx, "mw", ctx.task["payload"], trace: Traces.of(ctx.task["id"]), output: out)
  out
end

# Inner middleware: wraps conf.mw's output; short-circuits conf.mw_skip without calling next.
M2 = lambda do |ctx, nxt|
  next nxt.call unless MW_TASKS.include?(ctx.task["name"])

  Traces.add(ctx.task["id"], "m2")
  next({ skipped: true }) if ctx.task["name"] == "conf.mw_skip"

  { wrapped: nxt.call }
end
```

```go [Go]
// m1 is the outer middleware: it runs first and reports what ran inside it and the output it got back.
func m1(ec *EC, next func() (any, error)) (any, error) {
	if !mwTask(ec) {
		return next()
	}
	trace(ec.Task.ID, "m1")
	out, err := next()
	if err != nil {
		return out, err
	}
	if _, rerr := report(ec, "mw", taskPayload(ec), map[string]any{"trace": traceOf(ec.Task.ID), "output": out}); rerr != nil {
		return nil, rerr
	}
	return out, nil
}

// m2 is the inner middleware: it wraps conf.mw's output and short-circuits conf.mw_skip without calling next.
func m2(ec *EC, next func() (any, error)) (any, error) {
	if !mwTask(ec) {
		return next()
	}
	trace(ec.Task.ID, "m2")
	if ec.Task.Name == "conf.mw_skip" {
		return map[string]any{"skipped": true}, nil
	}
	out, err := next()
	if err != nil {
		return out, err
	}
	return map[string]any{"wrapped": out}, nil
}
```

```rust [Rust]

/// Outer middleware: runs first, reports what ran inside it and the output it got back.
fn m1(ctx: &Ctx, next: &dyn Fn() -> joobq::Result<Value>) -> joobq::Result<Value> {
    if !MW_TASKS.contains(&ctx.task.name.as_str()) {
        return next();
    }
    trace(&ctx.task.id, "m1");
    let out = next()?;
    report(ctx, "mw", &ctx.task.payload, json!({"trace": traced(&ctx.task.id), "output": out}))?;
    Ok(out)
}

/// Inner middleware: wraps conf.mw's output; short-circuits conf.mw_skip without calling next.
fn m2(ctx: &Ctx, next: &dyn Fn() -> joobq::Result<Value>) -> joobq::Result<Value> {
    if !MW_TASKS.contains(&ctx.task.name.as_str()) {
        return next();
    }
    trace(&ctx.task.id, "m2");
    if ctx.task.name == "conf.mw_skip" {
        return Ok(json!({"skipped": true}));
    }
    Ok(json!({"wrapped": next()?}))
}
```

```java [Java]
/** Outer middleware: runs first, reports what ran inside it and the output it got back. */
static final Middleware M1 = (ctx, next) -> {
    if (!MW_TASKS.contains(ctx.getTask().name())) return next.call();
    String id = ctx.getTask().id();
    trace(id, "m1");
    Object out = next.call();
    report(ctx, "mw", ctx.getTask().payload(), map("trace", traceOf(id), "output", out));
    return out;
};

/** Inner middleware: wraps conf.mw's output; short-circuits conf.mw_skip without calling next. */
static final Middleware M2 = (ctx, next) -> {
    if (!MW_TASKS.contains(ctx.getTask().name())) return next.call();
    trace(ctx.getTask().id(), "m2");
    if (ctx.getTask().name().equals("conf.mw_skip")) return map("skipped", true);
    return map("wrapped", next.call());
};
```

```php [PHP]
/** Outer middleware: runs first, reports what ran inside it and the output it got back. */
function m1(ExecutionContext $ctx, callable $next): mixed
{
    if (!in_array($ctx->task['name'] ?? '', MW_TASKS, true)) {
        return $next();
    }
    $id = (string)$ctx->task['id'];
    Traces::add($id, 'm1');
    $out = $next();
    report($ctx, 'mw', (array)($ctx->task['payload'] ?? []), ['trace' => Traces::$all[$id], 'output' => (object)$out]);
    return $out;
}

/** Inner middleware: wraps conf.mw's output; short-circuits conf.mw_skip without calling next. */
function m2(ExecutionContext $ctx, callable $next): mixed
{
    if (!in_array($ctx->task['name'] ?? '', MW_TASKS, true)) {
        return $next();
    }
    Traces::add((string)$ctx->task['id'], 'm2');
    if ($ctx->task['name'] === 'conf.mw_skip') {
        return ['skipped' => true];
    }
    return ['wrapped' => $next()];
}
```

```csharp [.NET]
/// <summary>Outer middleware: runs first, reports what ran inside it and the output it got back.</summary>
static async Task<object?> M1(ExecutionContext ctx, Func<Task<object?>> next)
{
    if (!MwTasks.Contains(ctx.Task.Name)) return await next();
    Traces.Add(ctx.Task.Id, "m1");
    var output = await next();
    await Report(ctx, "mw", ctx.Task.Payload, new() { ["trace"] = Traces.Of(ctx.Task.Id), ["output"] = output });
    return output;
}

/// <summary>Inner middleware: wraps conf.mw's output; short-circuits conf.mw_skip without calling next.</summary>
static async Task<object?> M2(ExecutionContext ctx, Func<Task<object?>> next)
{
    if (!MwTasks.Contains(ctx.Task.Name)) return await next();
    Traces.Add(ctx.Task.Id, "m2");
    if (ctx.Task.Name == "conf.mw_skip") return new Dictionary<string, object?> { ["skipped"] = true };
    return new Dictionary<string, object?> { ["wrapped"] = await next() };
}
```

```elixir [Elixir]
# Outer middleware: runs first, reports what ran inside it and the output it got back.
defmodule Conformance.M1 do
  @behaviour JoobQ.Middleware

  @impl JoobQ.Middleware
  def call(%JoobQ.Job{type: type} = job, next, _opts) when type in ["conf.mw", "conf.mw_skip"] do
    Conformance.Traces.add(job.jid, "m1")
    returned = next.()
    output = with {:ok, output} <- returned, do: output
    Conformance.report("mw", job.payload, %{trace: Conformance.Traces.of(job.jid), output: output})
    returned
  end

  def call(_job, next, _opts), do: next.()
end

# Inner middleware: wraps conf.mw's output; short-circuits conf.mw_skip without calling next.
defmodule Conformance.M2 do
  @behaviour JoobQ.Middleware

  @impl JoobQ.Middleware
  def call(%JoobQ.Job{type: "conf.mw_skip"} = job, _next, _opts) do
    Conformance.Traces.add(job.jid, "m2")
    {:ok, %{skipped: true}}
  end

  def call(%JoobQ.Job{type: "conf.mw"} = job, next, _opts) do
    Conformance.Traces.add(job.jid, "m2")
    with {:ok, output} <- next.(), do: {:ok, %{wrapped: output}}
  end

  def call(_job, next, _opts), do: next.()
end
```

:::

::: details Not in every language
- **Crystal:** SDK worker middleware: JoobQ Core's middleware is a different contract (it wraps each job and returns no output).
:::

*Tested against a real server in every language shown.*
<!-- /snippet -->

Every SDK is tested for the order (`m1`, `m2`, handler), the output wrapping and the short-circuit. JoobQ Core's own middleware for Crystal jobs (`JoobQ::Middleware`: `matches?` and `call`) is a different
contract: it wraps each job and returns no output.
