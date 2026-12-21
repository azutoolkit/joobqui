# Sagas and compensation

::: info JoobQ Pro
**Sagas: a JoobQ Pro feature.** JoobQ Pro ships in the open-source `joobq` shard and is on in every JoobQUI server. It needs no key. [Core and Pro](../../evaluate/README.md#core-and-pro) · [Pro features index](../../reference/pro-index.md)
:::

A step can name a **compensation**: the handler that undoes it. When a later step fails for good, the compensations of the
steps that completed run, newest first; then the run is `failed`. A compensation's input is the step's output, unless the
compensation names an input reference of its own (below, the reservation id).

<!-- snippet:wf-saga -->
::: code-group

```crystal [Crystal]
workflow "conf-saga-#{LANG}" do
  step "reserve", Reserve, input: {probe: input(:probe)}, compensate: compensation(Release, input: ref("steps.reserve.output.reservation"))
  step "charge", Charge
end,
```

```python [Python]
wf("saga").step("reserve", reserve, input={"probe": input("probe")},
                compensate=compensation(release, input=output("reserve", "reservation")))
          .step("charge", charge),
```

```ts [TypeScript]
wf('saga')
  .step('reserve', async (i: any) => ({ reservation: `res-${i.probe}` }), {
    input: { probe: input('probe') },
    compensate: compensation(async (i: any) => ({ released: i }), { input: output('reserve', 'reservation') }),
  })
  .step('charge', charge),
```

```ruby [Ruby]
wf("saga")
  .step("reserve", ->(i, _ctx) { { reservation: "res-#{i['probe']}" } }, input: { probe: input("probe") },
                                                                         compensate: compensation(->(i, _ctx) { { released: i } }, input: output("reserve", "reservation")))
  .step("charge", CHARGE),
```

```go [Go]
wf("saga").
	Step("reserve", func(in map[string]any, ec *EC) (any, error) {
		return map[string]any{"reservation": fmt.Sprintf("res-%v", in["probe"])}, nil
	}, joobq.WithInput(map[string]any{"probe": joobq.Input("probe")}),
		joobq.WithCompensate(joobq.Compensation(func(in map[string]any, ec *EC) (any, error) {
			return map[string]any{"released": in["value"]}, nil
		}, joobq.Output("reserve", "reservation")))).
	Step("charge", charge),
```

```rust [Rust]
wf("saga")
    .step_with("reserve", |i: Value, _ctx: &Ctx| Ok(json!({"reservation": format!("res-{}", i["probe"].as_str().unwrap_or(""))})), StepOptions {
        input: json!({"probe": input(Some("probe"))}),
        compensate: Some(Compensation::new(|i: Value, _ctx: &Ctx| Ok(json!({"released": i})), Some(output("reserve", Some("reservation"))))),
        ..Default::default()
    })
    .step("charge", |_i: Value, _ctx: &Ctx| Err(Error::non_retryable("card declined"))),
```

```java [Java]
wf("saga")
    .step("reserve", (i, ctx) -> map("reservation", "res-" + m(i).get("probe")),
        StepOptions.input(map("probe", DSL.input("probe")))
            .compensate(DSL.compensation((i, ctx) -> map("released", i), DSL.output("reserve", "reservation"))))
    .step("charge", Worker::charge),
```

```php [PHP]
wf('saga')
    ->step('reserve', fn ($i, $ctx) => ['reservation' => 'res-' . $i['probe']], input: ['probe' => DSL::input('probe')],
        compensate: DSL::compensation(fn ($i, $ctx) => ['released' => $i], DSL::output('reserve', 'reservation')))
    ->step('charge', fn ($i, $ctx) => throw new NonRetryableException('card declined')),
```

```csharp [.NET]
Wf("saga")
    .Step("reserve", (i, ctx) => Task.FromResult<object?>(new { reservation = "res-" + i?["probe"]?.GetValue<string>() }), input: new { probe = Dsl.Input("probe") },
        compensate: Dsl.Compensation((i, ctx) => Task.FromResult<object?>(new { released = i }), Dsl.Output("reserve", "reservation")))
    .Step("charge", (i, ctx) => throw new NonRetryableException("card declined")),
```

```elixir [Elixir]
def saga do
  release = compensation(fn input, _job -> {:ok, %{released: input}} end, input: output("reserve", "reservation"))

  wf("saga")
  |> step("reserve", fn input, _job -> {:ok, %{reservation: "res-#{input.probe}"}} end,
    input: %{probe: input("probe")},
    compensate: release
  )
  |> step("charge", &Steps.charge/2)
end
```

:::

*Tested against a real server in every language shown.*
<!-- /snippet -->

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
first, when the run fails after the node completed. A skipped node (`only_if`) is not compensated.

<!-- snippet:wf-wait-compensation -->
::: code-group

```crystal [Crystal]
workflow "conf-waitsaga-#{LANG}" do
  timer "hold", for: 300.milliseconds, compensate: compensation(ReleaseHold, input: ref("steps.hold.output"))
  step "charge", Charge
end,
```

```python [Python]
wf("waitsaga").timer("hold", for_ms=300, compensate=compensation(release_hold, input=output("hold")))
              .step("charge", charge),
```

```ts [TypeScript]
wf('waitsaga').timer('hold', { forMs: 300, compensate: compensation(releaseHold, { input: output('hold') }) })
  .step('charge', charge),
```

```ruby [Ruby]
wf("waitsaga").timer("hold", for_ms: 300, compensate: compensation(RELEASE_HOLD, input: output("hold")))
              .step("charge", CHARGE),
```

```go [Go]
wf("waitsaga").
	TimerWith("hold", 300, joobq.WithCompensate(joobq.Compensation(func(in map[string]any, ec *EC) (any, error) {
		return map[string]any{"released_hold": in}, nil
	}, joobq.Output("hold")))).
	Step("charge", charge),
```

```rust [Rust]
wf("waitsaga")
    .timer_with("hold", 300, WaitOptions { compensate: Some(Compensation::new(release_hold, Some(output("hold", None)))), ..Default::default() })
    .step("charge", charge),
```

```java [Java]
wf("waitsaga")
    .timer("hold", 300, WaitOptions.none().compensate(DSL.compensation(Worker::releaseHold, DSL.output("hold"))))
    .step("charge", Worker::charge),
```

```php [PHP]
wf('waitsaga')->timer('hold', 300, compensate: DSL::compensation('release_hold', DSL::output('hold')))
    ->step('charge', 'charge'),
```

```csharp [.NET]
Wf("waitsaga").Timer("hold", 300, compensate: Dsl.Compensation(ReleaseHold, Dsl.Output("hold"))).Step("charge", Charge),
```

```elixir [Elixir]
def waitsaga do
  wf("waitsaga")
  |> timer("hold", for_ms: 300, compensate: compensation(&Steps.release_hold/2, input: output("hold")))
  |> step("charge", &Steps.charge/2)
end
```

:::

*Tested against a real server in every language shown.*
<!-- /snippet -->

The timer `hold` completes, then `charge` fails for good: `hold`'s compensation runs and the run is `failed`.
