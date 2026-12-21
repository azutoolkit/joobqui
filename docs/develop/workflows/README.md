# Durable workflows

::: info JoobQ Pro
**Workflows: a JoobQ Pro feature.** JoobQ Pro ships in the open-source `joobq` shard and is on in every JoobQUI server. It needs no key. [Core and Pro](../../evaluate/README.md#core-and-pro) · [Pro features index](../../reference/pro-index.md)
:::

A workflow is code: a **blueprint** of nodes (steps, parallel groups, sequences, signal waits, timers) and the queries it
answers. **The JoobQ Pro engine conducts every run**, as it does a Crystal workflow's: it decides each step
(dependencies, retries with backoff, compensation, waits, the workflow timeout) and keeps the run's history in Redis, so a
run survives any worker crash.

## Define a workflow

A step names a handler and its input. Inputs are **references** resolved against the run's input and the outputs of the
steps before: `input()`, `input("k")`, `output("step")`, `output("step", "k")`, `ref("steps.a.output.k")`. A reference to
an unknown or a later step is an error when the blueprint is built.

<!-- snippet:wf-steps -->
::: code-group

```crystal [Crystal]
workflow "conf-steps-#{LANG}" do
  step "a", StepA, input: {x: input(:x)}
  step "b", StepB, input: {v: ref("steps.a.output.doubled")}
end,
```

```python [Python]
wf("steps").step("a", step_a, input={"x": input("x")}).step("b", step_b, input={"v": output("a", "doubled")}),
```

```ts [TypeScript]
wf('steps')
  .step('a', async (i: any, ctx: Ctx) => ({ doubled: i.x * 2, tenant: ctx.context.tenant_id }), { input: { x: input('x') } })
  .step('b', async (i: any) => ({ plus_one: i.v + 1 }), { input: { v: output('a', 'doubled') } }),
```

```ruby [Ruby]
wf("steps")
  .step("a", ->(i, ctx) { { doubled: i["x"] * 2, tenant: ctx.context["tenant_id"] } }, input: { x: input("x") })
  .step("b", ->(i, _ctx) { { plus_one: i["v"] + 1 } }, input: { v: output("a", "doubled") }),
```

```go [Go]
wf("steps").
	Step("a", func(in map[string]any, ec *EC) (any, error) {
		return map[string]any{"doubled": num(in["x"]) * 2, "tenant": ec.Meta["tenant_id"]}, nil
	}, joobq.WithInput(map[string]any{"x": joobq.Input("x")})).
	Step("b", func(in map[string]any, ec *EC) (any, error) {
		return map[string]any{"plus_one": num(in["v"]) + 1}, nil
	}, joobq.WithInput(map[string]any{"v": joobq.Output("a", "doubled")})),
```

```rust [Rust]
wf("steps")
    .step_with("a", |i: Value, ctx: &Ctx| Ok(json!({"doubled": i["x"].as_i64().unwrap_or(0) * 2, "tenant": ctx.context.get("tenant_id")})),
        StepOptions { input: json!({"x": input(Some("x"))}), ..Default::default() })
    .step_with("b", |i: Value, _ctx: &Ctx| Ok(json!({"plus_one": i["v"].as_i64().unwrap_or(0) + 1})),
        StepOptions { input: json!({"v": output("a", Some("doubled"))}), ..Default::default() }),
```

```java [Java]
wf("steps")
    .step("a", (i, ctx) -> map("doubled", num(m(i).get("x")) * 2, "tenant", ctx.context().get("tenant_id")),
        StepOptions.input(map("x", DSL.input("x"))))
    .step("b", (i, ctx) -> map("plus_one", num(m(i).get("v")) + 1), StepOptions.input(map("v", DSL.output("a", "doubled")))),
```

```php [PHP]
wf('steps')
    ->step('a', fn ($i, $ctx) => ['doubled' => $i['x'] * 2, 'tenant' => $ctx->context['tenant_id'] ?? null], input: ['x' => DSL::input('x')])
    ->step('b', fn ($i, $ctx) => ['plus_one' => $i['v'] + 1], input: ['v' => DSL::output('a', 'doubled')]),
```

```csharp [.NET]
Wf("steps")
    .Step("a", (i, ctx) => Task.FromResult<object?>(new { doubled = Num(i?["x"]) * 2, tenant = ctx.Context.GetValueOrDefault("tenant_id")?.GetValue<string>() }),
        input: new { x = Dsl.Input("x") })
    .Step("b", (i, ctx) => Task.FromResult<object?>(new { plus_one = Num(i?["v"]) + 1 }), input: new { v = Dsl.Output("a", "doubled") }),
```

```elixir [Elixir]
def steps do
  wf("steps")
  |> step("a", fn input, job -> {:ok, %{doubled: input.x * 2, tenant: job.context["tenant_id"]}} end,
    input: %{x: input("x")}
  )
  |> step("b", fn input, _job -> {:ok, %{plus_one: input.v + 1}} end, input: %{v: output("a", "doubled")})
end
```

:::

*Tested against a real server in every language shown.*
<!-- /snippet -->

## What happens to it

1. When the worker starts, before it registers itself, it sends each workflow's blueprint (`POST /sdk/blueprints`). The
   gateway keeps the blueprint's fields, checks them (unique node names, references to steps it has, no reserved names),
   and versions it by the SHA-256 of its canonical JSON. A known hash changes nothing; a new one is kept beside the old ones
   (the newest 50) and runs started from then on use it, while runs in flight keep theirs.
2. The gateway compiles the blueprint into an engine definition on the blueprint's `task_queue`. A start's own `task_queue`
   is ignored: the blueprint's applies.
3. The engine sends each step to the workers of that queue as a task of its own: `kind: "activity"` named
   `<workflow>/<step>` (or `kind: "compensation"`, `<workflow>/<step>/compensate`), with the run's input as `payload` and
   the finished steps' outputs as `checkpoints`. The worker resolves the step's references and runs the handler **once**,
   then completes or fails the task like a job.
4. The run's output is the engine's: each step's output by name.

```mermaid
sequenceDiagram
  autonumber
  participant W as SDK worker (task_queue)
  participant P as Producer (SDK client)
  participant G as SDK gateway
  participant E as JoobQ Pro engine (in the server)
  participant R as Redis
  W->>G: POST /sdk/blueprints (versioned by SHA-256)
  P->>G: POST /sdk/workflows {name, input}
  G->>E: start a run of the blueprint on its task_queue
  loop every step the engine decides
    E->>R: history event, the step put on the task_queue
    W->>G: POST /sdk/tasks/poll
    G-->>W: task kind "activity", workflow/step, payload and checkpoints
    W->>W: resolve the references, run the handler once
    W->>G: ack: complete with the output, or fail
    G->>E: the step completed or failed
    Note over E: next step, a retry by the step's policy, or compensation
  end
  E->>R: run completed: each step's output by name
  P->>G: GET /sdk/workflows/:id/result
```

<p class="diagram-caption">The engine decides; the worker only runs steps. A worker that dies holding a step loses its
lease, and the engine retries the step if it declares retries.</p>

A blueprint whose name a Crystal workflow already uses is refused with `409`; a reference to an unknown step, a duplicate
name or a query named `state` or `steps` is `422`.

## Start a run

`POST /api/v1/sdk/workflows {name, input?, context?, id?, search_attributes?, build?}` answers
`201 {id, created, status}`: a run of the newest registered blueprint (a name no blueprint registered is `422`);
starting a known id is a no-op (`created: false`). The SDK methods are `start_workflow`
(Python, Ruby, Rust), `startWorkflow` (TypeScript, Java, PHP), `StartWorkflow` (Go) and `StartWorkflowAsync` (.NET); the
Python client also has `start(blueprint, input)`. The console starts runs with `POST /api/v1/workflows`.

## Recovery

A worker that dies holding a step loses its lease, which fails that attempt as retryable (`LeaseExpired`): the step runs
again after a crash **only if it declares retries**, as in Crystal. One attempt of a step may run up to 24 hours (a dead
worker is noticed sooner, by its lease). Every language is tested by killing a worker (SIGKILL) in the middle of a step and
restarting it: the finished step is not run again and the interrupted one completes on a later attempt.

## Versions that must match

Every process that conducts JoobQ Pro workflows on the same Redis (Crystal workers included) must run **JoobQ Pro 0.4.1
or later** (the `joobq_pro` shard until 0.8, part of the `joobq` shard from 0.9.0). The engine's queue names (`wf_activities` and
`<namespace>.wf_activities`, each with any `~<set>` or `:<task queue>` suffix) are refused for jobs, schedules and polls.
