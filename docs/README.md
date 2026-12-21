---
description: >-
  JoobQUI is the self-hosted server and console for JoobQ: background jobs and durable workflows in ten languages, on
  your own Redis and PostgreSQL.
---

# JoobQUI

Background jobs and durable workflows, in ten languages. JoobQ Core queues and jobs, JoobQ Pro workflows, and the
JoobQUI server and console that run them on your own Redis and PostgreSQL. All of it is free and MIT licensed: there
is no licence key and the server makes no call to JoobQ.

| Part | What it gives you |
|---|---|
| [**Jobs (Core)**](./develop/jobs.md) | Enqueue now, later or at a time; retries with backoff, a dead letter queue, sealed fields, unique keys, schedules and worker middleware. |
| [**Workflows (Pro)**](./develop/workflows/README.md) | Steps the JoobQ Pro engine conducts, with retries, timeouts, heartbeats, sagas, signals, timers, queries and client reads. |
| [**Ten languages**](./reference/feature-matrix.md) | Crystal runs on the JoobQ libraries; Python, TypeScript, Ruby, Go, Rust, Java, PHP, .NET and Elixir use thin SDKs over the gateway. The examples in this documentation are the workers of the SDK test suite, run against a real server in every language. |
| [**The console**](./operate/README.md) | Queues, jobs, dead letters, workers, schedules, workflows, roles, single sign-on, two-factor authentication and an audit log. |

Start with the [Quickstart](./quickstart.md): from an empty host to a job your own code has run.

## Pick your track

### Developers

Write jobs and workflows in the language you already use. [Read the guide](./start/developers.md).

- [Quickstart](./quickstart.md)
- [Install an SDK and connect](./develop/README.md)
- [Jobs, retries and schedules](./develop/jobs.md)
- [Durable workflows](./develop/workflows/README.md)

### Infra and platform teams

Run it on your own PostgreSQL and Redis, and keep it healthy. [Read the guide](./start/platform.md).

- [Self-hosted server](./operate/README.md)
- [Configuration](./reference/configuration.md)
- [Scale the server](./operate/scale/README.md)
- [Workers](./workers/README.md)
- [Monitoring and upgrades](./operate/monitoring.md)

### Tech directors and managers

What JoobQ is, what it costs to run, and who controls what. [Read the guide](./start/leaders.md).

- [Understanding JoobQ](./evaluate/README.md)
- [Architecture at a glance](./evaluate/architecture.md)
- [Core and Pro](./evaluate/README.md#core-and-pro)
- [Security model](./evaluate/security.md)

## The same job in every language

A job is a named handler on a queue, defined once with its retries; a returned value completes it, an exception fails it.
Pick a language.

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

Then a worker connects to the server's SDK gateway with the origin and the SDK token and long-polls for tasks:
[SDKs: install and connect](./develop/README.md) has the install steps for every language.

## Operate it from one place

![The JoobQUI console's Overview page: active workflows, jobs per second, failed jobs, worker nodes and p99 latency, with throughput and latency charts and the queues below.](./screenshots/overview-light.webp)

*The console's Overview page (mock data). Queues, jobs, dead letters, workers, schedules, workflows, access and audit each have a page of their own.*

