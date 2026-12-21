# Batch enqueue and batches

Two different things share the word:

| | Batch enqueue | Batches |
|---|---|---|
| Edition | Core | Pro |
| What it is | One call that stores up to 500 jobs | A group of jobs with callbacks when the group finishes |
| Where | All 9 SDKs (`enqueue_many`), `POST /api/v1/sdk/jobs/batch` | All 9 SDKs (`create_batch`), `POST /api/v1/sdk/batches`; Crystal (`JoobQPro::Batch`) |

## Batch enqueue (Core)

`enqueue_many` (`enqueueMany`, `EnqueueMany`, `EnqueueManyAsync`) sends jobs with `POST /sdk/jobs/batch`
`{jobs: [...]}`, each what `POST /sdk/jobs` takes, 1 to 500 per call (the Python client splits longer lists into calls of
500). Each job is stored as a single enqueue would store it (sealed fields sealed, a delay parks it, a held `unique_key`
answers `deduplicated`), in one pipeline, with **one** audit row (`sdk.job.enqueue_batch`).

- The answer is `201 {jobs: [{jid, queue, status}]}`, one per job, in order.
- **All or nothing on validation**: one invalid job refuses the whole batch with `422` naming it (`jobs[3]: ...`), and no
  job is stored.

## Batches with completion callbacks (Pro) {#pro-batches}

::: info JoobQ Pro
**Batches: a JoobQ Pro feature.** JoobQ Pro ships in the open-source `joobq` shard and is on in every JoobQUI server. It needs no key. [Core and Pro](../evaluate/README.md#core-and-pro) · [Pro features index](../reference/pro-index.md)
:::

A Pro batch groups jobs and enqueues **callback jobs** when the group reaches a point. One call creates, fills and seals
it: `create_batch(jobs, on_complete=, on_success=, on_failure=, description=)` (`createBatch`, `CreateBatch`,
`CreateBatchAsync`) sends `POST /api/v1/sdk/batches` with 1 to 1000 members, each what `POST /sdk/jobs` takes, and the
callbacks, each a job of the same shape. The answer is `201 {batch_id, total, jobs: [{jid, queue, status}]}`.

| Callback | Enqueued when |
|---|---|
| `on_failure` | the first member is dead-lettered |
| `on_complete` | every member has completed or been dead-lettered |
| `on_success` | every member has completed and none was dead-lettered |

- Each callback is written **once**, as an ordinary job that any worker of its queue runs (and, like any job, it is
  delivered at least once: make it safe to repeat). Its payload is the
  one you gave, with `batch: {id, kind, total, succeeded, failed}` set (replacing a `batch` key of your own). Its whole
  job is built when the batch is created; the Redis script that counts the outcome making it due also pushes it onto
  its queue, in the same step, so a crash or a retried call can neither lose it nor write it twice. Its jid is `batch-`
  and a SHA-256 of the batch id and the kind.
- A member counts once, when it completes or is dead-lettered (retries used up, a non-retryable error, a lease that
  expired with no retry left, a job that expired before it ran). A retry is not an outcome.
- `get_batch(id)` (`getBatch`, `GetBatch`, `GetBatchAsync`) reads `GET /api/v1/sdk/batches/:id`: `{batch_id, description,
  status, total, pending, succeeded, failed, created_at, finished_at}`. `status` is `pending`, then `success` (no member
  dead) or `complete`. It is a read: it writes nothing. A handler has both on its context.
- A batch-level `context` is merged key by key into each member's and callback's own context, whose keys win; on a
  handler's context, the handler's request context is the base.

<!-- snippet:batch -->
::: code-group

```python [Python]
@job("conf.produce_batch", queue=QUEUE)
def produce_batch_job(payload, ctx):
    probe = payload["probe"]
    members = [{"queue": QUEUE, "job_type": "conf.batchmember", "payload": {"probe": probe, "n": n, "fail": n == 3},
                "max_retries": 0} for n in (1, 2, 3)]
    done = {"queue": QUEUE, "job_type": "conf.batchdone", "payload": {"probe": probe}}
    res = ctx.create_batch(members, on_complete=done, on_failure=done, description="conformance " + probe)
    report(ctx, "produce_batch", payload, batch_id=res["batch_id"], total=res["total"])


@job("conf.batchdone", queue=QUEUE)
def batchdone_job(payload, ctx):
    batch = payload["batch"]  # {id, kind, total, succeeded, failed}
    status = ctx.get_batch(batch["id"])["status"]
    report(ctx, "batchdone", payload, kind=batch["kind"], total=batch["total"], succeeded=batch["succeeded"],
           failed=batch["failed"], status=status)
```

```ts [TypeScript]
defineJob({ name: 'conf.produce_batch', queue: QUEUE, perform: async (p, ctx) => {
  const members = [1, 2, 3].map((n) => ({ queue: QUEUE, jobType: 'conf.batchmember', payload: { probe: p.probe, n, fail: n === 3 }, maxRetries: 0 }))
  const done = { queue: QUEUE, jobType: 'conf.batchdone', payload: { probe: p.probe } }
  const res = await ctx.createBatch(members, { onComplete: done, onFailure: done, description: `conformance ${p.probe}` })
  return report(ctx, 'produce_batch', p, { batch_id: res.batchId, total: res.total })
} }),
defineJob({ name: 'conf.batchdone', queue: QUEUE, perform: async (p, ctx) => {
  const batch = p.batch // {id, kind, total, succeeded, failed}
  const status = (await ctx.getBatch(batch.id)).status
  return report(ctx, 'batchdone', p, { kind: batch.kind, total: batch.total, succeeded: batch.succeeded, failed: batch.failed, status })
} }),
```

```ruby [Ruby]
class ProduceBatchJob
  include JoobQ::Job
  job_name "conf.produce_batch"
  queue QUEUE
  def self.perform(p, ctx)
    probe = p["probe"]
    members = [1, 2, 3].map do |n|
      { queue: QUEUE, job_type: "conf.batchmember", payload: { probe: probe, n: n, fail: n == 3 }, max_retries: 0 }
    end
    done = { queue: QUEUE, job_type: "conf.batchdone", payload: { probe: probe } }
    res = ctx.create_batch(members, on_complete: done, on_failure: done, description: "conformance #{probe}")
    report(ctx, "produce_batch", p, batch_id: res["batch_id"], total: res["total"])
  end
end

class BatchDoneJob
  include JoobQ::Job
  job_name "conf.batchdone"
  queue QUEUE
  def self.perform(p, ctx)
    batch = p["batch"] # {id, kind, total, succeeded, failed}
    status = ctx.get_batch(batch["id"])["status"]
    report(ctx, "batchdone", p, kind: batch["kind"], total: batch["total"], succeeded: batch["succeeded"],
                                failed: batch["failed"], status: status)
  end
end
```

```go [Go]
joobq.DefineJob("conf.produce_batch", opts, func(p map[string]any, ec *EC) (any, error) {
	probe := p["probe"]
	members := []joobq.EnqueueJobInput{}
	for n := 1; n <= 3; n++ {
		members = append(members, joobq.EnqueueJobInput{Queue: queue, JobType: "conf.batchmember",
			Payload: map[string]any{"probe": probe, "n": n, "fail": n == 3}})
	}
	done := &joobq.EnqueueJobInput{Queue: queue, JobType: "conf.batchdone", Payload: map[string]any{"probe": probe}}
	res, err := ec.CreateBatch(members, joobq.BatchOptions{OnComplete: done, OnFailure: done,
		Description: fmt.Sprintf("conformance %v", probe)})
	if err != nil {
		return nil, err
	}
	return report(ec, "produce_batch", p, map[string]any{"batch_id": res.BatchID, "total": res.Total})
}),
joobq.DefineJob("conf.batchdone", opts, func(p map[string]any, ec *EC) (any, error) {
	batch, _ := p["batch"].(map[string]any) // {id, kind, total, succeeded, failed}
	id, _ := batch["id"].(string)
	status, err := ec.GetBatch(id)
	if err != nil {
		return nil, err
	}
	return report(ec, "batchdone", p, map[string]any{"kind": batch["kind"], "total": batch["total"],
		"succeeded": batch["succeeded"], "failed": batch["failed"], "status": status.Status})
}),
```

```rust [Rust]
JobDef::new("conf.produce_batch", queue.clone(), move |p: Value, ctx: &Ctx| {
    let member = |n: i64| EnqueueJob {
        queue: batch_queue.clone(), job_type: "conf.batchmember".into(),
        payload: json!({"probe": p["probe"], "n": n, "fail": n == 3}), max_retries: 0, ..Default::default()
    };
    let done = EnqueueJob { queue: batch_queue.clone(), job_type: "conf.batchdone".into(), payload: json!({"probe": p["probe"]}), ..Default::default() };
    let res = ctx.create_batch(vec![member(1), member(2), member(3)], BatchOptions {
        on_complete: Some(done.clone()), on_failure: Some(done),
        description: Some(format!("conformance {}", p["probe"].as_str().unwrap_or(""))), ..Default::default()
    })?;
    report(ctx, "produce_batch", &p, json!({"batch_id": res.batch_id, "total": res.total}))
}),
JobDef::new("conf.batchdone", queue.clone(), |p: Value, ctx: &Ctx| {
    let batch = &p["batch"]; // {id, kind, total, succeeded, failed}
    let status = ctx.get_batch(batch["id"].as_str().unwrap_or(""))?;
    report(ctx, "batchdone", &p, json!({"kind": batch["kind"], "total": batch["total"], "succeeded": batch["succeeded"],
        "failed": batch["failed"], "status": status.status}))
}),
```

```java [Java]
JobDefinition.of("conf.produce_batch", QUEUE, 3, (p, ctx) -> {
    Object probe = m(p).get("probe");
    List<BatchJob> members = new ArrayList<>();
    for (int n = 1; n <= 3; n++) members.add(BatchJob.of(batchmember, map("probe", probe, "n", n, "fail", n == 3)));
    BatchJob done = BatchJob.of(batchdone, map("probe", probe));
    BatchCreated res = ctx.createBatch(members, new BatchOptions().onComplete(done).onFailure(done)
        .description("conformance " + probe));
    return report(ctx, "produce_batch", p, map("batch_id", res.batchId(), "total", res.total()));
}),
```

```php [PHP]
final class ProduceBatchJob extends ConfJob
{
    public static function jobName(): string { return 'conf.produce_batch'; }
    public static function perform(array $p, ExecutionContext $ctx): mixed
    {
        $members = [];
        foreach ([1, 2, 3] as $n) {
            $members[] = ['queue' => QUEUE, 'job_type' => 'conf.batchmember',
                'payload' => ['probe' => $p['probe'], 'n' => $n, 'fail' => $n === 3], 'max_retries' => 0];
        }
        $done = ['queue' => QUEUE, 'job_type' => 'conf.batchdone', 'payload' => ['probe' => $p['probe']]];
        $res = $ctx->createBatch($members, ['on_complete' => $done, 'on_failure' => $done, 'description' => 'conformance ' . $p['probe']]);
        return report($ctx, 'produce_batch', $p, ['batch_id' => $res['batch_id'] ?? null, 'total' => $res['total'] ?? null]);
    }
}

final class BatchDoneJob extends ConfJob
{
    public static function jobName(): string { return 'conf.batchdone'; }
    public static function perform(array $p, ExecutionContext $ctx): mixed
    {
        $batch = $p['batch']; // [id, kind, total, succeeded, failed]
        $status = $ctx->getBatch($batch['id'])['status'] ?? null;
        return report($ctx, 'batchdone', $p, ['kind' => $batch['kind'], 'total' => $batch['total'],
            'succeeded' => $batch['succeeded'], 'failed' => $batch['failed'], 'status' => $status]);
    }
}
```

```csharp [.NET]
JobDefinition.Define("conf.produce_batch", Queue, 3, async (p, ctx) =>
{
    var probe = p?["probe"]?.GetValue<string>();
    var members = new[] { 1, 2, 3 }.Select(n =>
        new BatchJob(Queue, "conf.batchmember", new { probe, n, fail = n == 3 }, MaxRetries: 0)).ToList();
    var done = new BatchJob(Queue, "conf.batchdone", new { probe });
    var res = await ctx.CreateBatchAsync(members, onComplete: done, onFailure: done, description: "conformance " + probe);
    return await Report(ctx, "produce_batch", p, new() { ["batch_id"] = res.BatchId, ["total"] = res.Total });
}),
JobDefinition.Define("conf.batchdone", Queue, 3, async (p, ctx) =>
{
    var batch = p!["batch"]!; // {id, kind, total, succeeded, failed}
    var status = await ctx.GetBatchAsync(batch["id"]!.GetValue<string>());
    return await Report(ctx, "batchdone", p, new()
    {
        ["kind"] = batch["kind"]?.GetValue<string>(), ["total"] = Num(batch["total"]), ["succeeded"] = Num(batch["succeeded"]),
        ["failed"] = Num(batch["failed"]), ["status"] = status.Status,
    });
}),
```

```elixir [Elixir]
defmodule Conformance.ProduceBatchJob do
  use JoobQ.Worker, queue: "conf", job_type: "conf.produce_batch"

  @impl JoobQ.Worker
  def perform(%JoobQ.Job{payload: p}) do
    queue = Conformance.queue()
    members = for n <- 1..3, do: {queue, "conf.batchmember", %{probe: p["probe"], n: n, fail: n == 3}, max_retries: 0}
    done = {queue, "conf.batchdone", %{probe: p["probe"]}}
    opts = [on_complete: done, on_failure: done, description: "conformance #{p["probe"]}"]
    {:ok, batch} = JoobQ.create_batch(members, opts)
    Conformance.report("produce_batch", p, %{batch_id: batch["batch_id"], total: batch["total"]})
  end
end

defmodule Conformance.BatchDoneJob do
  use JoobQ.Worker, queue: "conf", job_type: "conf.batchdone"

  # The gateway's callback: its payload carries the batch, %{"id", "kind", "total", "succeeded", "failed"}.
  @impl JoobQ.Worker
  def perform(%JoobQ.Job{payload: %{"batch" => batch} = p}) do
    {:ok, %{"status" => status}} = JoobQ.get_batch(batch["id"])
    counts = Map.take(batch, ["kind", "total", "succeeded", "failed"])
    Conformance.report("batchdone", p, Map.put(counts, "status", status))
  end
end
```

:::

::: details Not in every language
- **Crystal:** Gateway-mediated Pro batches: Crystal uses `JoobQPro::Batch` directly.
:::

*Tested against a real server in every language shown.*
<!-- /snippet -->

The worker above creates a batch of three members, the third of which fails with no retry left. `conf.batchdone` runs
twice: once as `on_failure` (`failed: 1`) as soon as the third member is dead, and once as `on_complete` (`succeeded: 2,
failed: 1`), when `get_batch` already answers `complete`.

### Rules

- Validation is all or nothing: one invalid member or callback refuses the batch with `422` naming it (`jobs[2]: ...`,
  `on_failure: ...`) and nothing is stored. The record and the members are written in one Redis transaction.
- The request body is at most 256 KiB (`413 payload_too_large` above it), which can bound a batch of large payloads
  before the 1000-member limit.
- A member may not set a `unique_key` (`422 batch_member_unique`): a deduplicated member would never finish, and neither
  would its batch. Two members may not share a `jid`.
- A callback may not set `encrypt_fields` (it waits in the batch record, unsealed, until it fires), a `unique_key` or a
  `unique_mode`, a `delay_ms` or a `run_at_ms` (it runs when the batch gets there). Its `expires_ms` counts from when it
  is enqueued.
- In Go, `MaxRetries: 0` is not sent (the field is `omitempty`), so the server's default of 3 applies; for a member that
  must not be retried, return `joobq.NewNonRetryableError` from its handler.

### Limits

- A batch is kept at least 30 days after its creation and after its last outcome; when a member is due later or lives
  longer, until its due time plus its lifetime plus 7 days. After that `get_batch` answers `404`, and an outcome that
  finds no batch is not counted (the gateway logs a warning with the batch id).
- A dead member that you re-drive from the console does not change a batch that already counted it. A member you delete
  from its queue in the console never reports, so its batch stays `pending`.
- If Redis is unreachable when a member ends, its outcome is not recorded and the worker's call fails, so the worker
  reports it again; the count and the callbacks happen once, on the call that reaches Redis.

### Crystal

JoobQ Pro's `JoobQPro::Batch` groups Crystal jobs and runs callback jobs when the group is done: `on_complete`,
`on_success` and `on_failure` take a `BatchCallback` class. Members are added with `add_job` inside `jobs { ... }`, which
seals the batch when the block ends; `status` answers `Pending` (not sealed yet), `Running`, then `Success` (no member
failed) or `Complete`. It needs a `Durable::Batches` service. See the JoobQ Pro documentation for the full API. The SDK
batches above are the gateway's own: a Crystal batch and an SDK batch do not see each other.
