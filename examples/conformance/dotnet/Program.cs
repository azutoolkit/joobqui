// .NET conformance worker (script/sdk-conformance, templates/sdks/CONTRACT.md).
using System;
using System.Collections.Generic;
using System.Linq;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json.Nodes;
using System.Threading.Tasks;
using JoobQ;

namespace Conformance
{
    /// <summary>worker_middleware: task id -> what ran, in order. Static state, as an application keeps its own.</summary>
    public static class Traces
    {
        private static readonly Dictionary<string, List<string>> All = new();

        /// <summary>Appends a mark to the task's trace and returns a copy of it.</summary>
        public static List<string> Add(string taskId, string mark)
        {
            lock (All)
            {
                if (!All.TryGetValue(taskId, out var list)) All[taskId] = list = new List<string>();
                list.Add(mark);
                return new List<string>(list);
            }
        }

        public static List<string> Of(string taskId)
        {
            lock (All) return All.TryGetValue(taskId, out var list) ? new List<string>(list) : new List<string>();
        }
    }

    // #region wf-non-retryable-error
    /// <summary>A failure the <c>nonretry</c> workflow lists as non-retryable: its class name is the error type the engine matches.</summary>
    public sealed class CardDeclined : Exception
    {
        public CardDeclined(string message) : base(message) { }
    }
    // #endregion wf-non-retryable-error

    public static class Program
    {
        static readonly string Lang = Env("CONF_LANG");
        static readonly string Queue = Env("CONF_QUEUE");
        static readonly string WfQueue = Env("CONF_WF_QUEUE");
        static readonly string Results = Env("CONF_RESULTS_QUEUE");
        static readonly string WorkerId = Env("CONF_WORKER_ID");

        static string Env(string k) => Environment.GetEnvironmentVariable(k) ?? "";
        static long NowMs() => DateTimeOffset.UtcNow.ToUnixTimeMilliseconds();
        static long Num(JsonNode? n) => n == null ? 0 : (long)n.GetValue<double>();

        static async Task<object?> Report(ExecutionContext ctx, string scenario, JsonNode? p, Dictionary<string, object?>? values = null)
        {
            var body = new Dictionary<string, object?> { ["scenario"] = scenario, ["probe"] = p?["probe"]?.GetValue<string>(), ["now_ms"] = NowMs() };
            if (values != null) foreach (var (k, v) in values) body[k] = v;
            await ctx.EnqueueJobAsync(Results, "conf.result", body);
            return null;
        }

        static readonly HashSet<string> MwTasks = new() { "conf.mw", "conf.mw_skip" };

        // #region middleware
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
        // #endregion middleware

        static WorkflowBlueprint Wf(string kind) => Dsl.Workflow($"conf-{kind}-{Lang}", taskQueue: WfQueue);

        /// <summary>
        /// What only the test suite needs on its worker: the service name the harness looks for, the lease TTL it
        /// chooses (CONF_LEASE_TTL_MS) and the two middlewares of the worker_middleware scenario. The worker reads all
        /// of them when it runs.
        /// </summary>
        static void SuiteSettings(JoobQClient client, JoobQWorker worker)
        {
            client.ServiceName = $"conformance-{Lang}";
            worker.LeaseTtlMs = long.TryParse(Env("CONF_LEASE_TTL_MS"), out var ttl) ? ttl : 30000;
            worker.Use(M1).Use(M2); // first added = outermost
        }

        public static async Task Main()
        {
            // #region job-sealed
            var sealedJob = JobDefinition.Define("conf.sealed", Queue, 3, (p, ctx) =>
                Report(ctx, "sealed", p, new()
                {
                    ["card_sha256"] = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(p!["card_number"]!.GetValue<string>()))).ToLowerInvariant(),
                    ["enqueued_before_ms"] = p?["enqueued_before_ms"] == null ? null : Num(p["enqueued_before_ms"]),
                }),
                encryptedFields: new[] { "card_number" });
            // #endregion job-sealed
            var runatJob = JobDefinition.Define("conf.runat", Queue, 3, (p, ctx) =>
                Report(ctx, "runat", p, new()
                {
                    ["enqueued_before_ms"] = p?["enqueued_before_ms"] == null ? null : Num(p["enqueued_before_ms"]),
                }));
            var optJob = JobDefinition.Define("conf.opt", Queue, 3, (p, ctx) =>
                Report(ctx, "opt", p, new() { ["tag"] = p?["tag"]?.GetValue<string>() }),
                uniqueTtlMs: 60000);
            var uniqueSlowJob = JobDefinition.Define("conf.uniqueslow", Queue, 3, async (p, ctx) =>
            {
                await Task.Delay(2000);
                return await Report(ctx, "uniqueslow", p, new() { ["n"] = Num(p?["n"]) });
            });
            var jobs = new List<JobDefinition>
            {
                // #region job-define
                JobDefinition.Define("conf.context", Queue, 3, (p, ctx) =>
                    Report(ctx, "context", p, new() { ["tenant"] = ctx.Context.GetValueOrDefault("tenant_id")?.GetValue<string>(), ["x"] = Num(p?["x"]) })),
                // #endregion job-define
                // #region job-retry
                JobDefinition.Define("conf.retry", Queue, 3, (p, ctx) =>
                {
                    if (ctx.Attempt < 3) throw new InvalidOperationException($"transient failure on attempt {ctx.Attempt}");
                    return Report(ctx, "retry", p, new() { ["attempt"] = ctx.Attempt });
                }),
                JobDefinition.Define("conf.dead", Queue, 3, async (p, ctx) =>
                {
                    await Report(ctx, "dead_attempt", p);
                    throw new NonRetryableException($"permanent failure {p?["probe"]}");
                }),
                // #endregion job-retry
                JobDefinition.Define("conf.exhaust", Queue, 1, (p, ctx) => throw new InvalidOperationException($"always failing {p?["probe"]}")),
                sealedJob,
                // #region job-delay
                JobDefinition.Define("conf.produce", Queue, 3, async (p, ctx) =>
                {
                    var before = NowMs(); // before the call: the gateway counts the delay from when it receives it
                    var jid = await ctx.EnqueueAsync(sealedJob, new { probe = p?["probe"]?.GetValue<string>(), card_number = p?["card_number"]?.GetValue<string>(), enqueued_before_ms = before }, new EnqueueOptions(DelayMs: 1500));
                    return await Report(ctx, "produce", p, new() { ["jid"] = jid });
                }),
                // #endregion job-delay
                runatJob,
                // #region job-run-at
                JobDefinition.Define("conf.produce_runat", Queue, 3, async (p, ctx) =>
                {
                    var before = NowMs(); // read before the enqueue call; the job runs at this absolute time + 1500ms
                    var jid = await ctx.EnqueueAsync(runatJob, new { probe = p?["probe"]?.GetValue<string>(), enqueued_before_ms = before }, new EnqueueOptions(RunAtMs: before + 1500));
                    return await Report(ctx, "produce_runat", p, new() { ["jid"] = jid });
                }),
                // #endregion job-run-at
                optJob,
                // #region job-options
                JobDefinition.Define("conf.produce_options", Queue, 3, async (p, ctx) =>
                {
                    var probe = p?["probe"]?.GetValue<string>();
                    var key = "optkey-" + probe;
                    await ctx.EnqueueAsync(optJob, new { probe, tag = "first" }, new EnqueueOptions(UniqueKey: key, ExpiresMs: 3600000, TimeoutMs: 60000));
                    await ctx.EnqueueAsync(optJob, new { probe, tag = "second" }, new EnqueueOptions(UniqueKey: key)); // same key -> deduplicated
                    return await Report(ctx, "produce_options", p);
                }),
                // #endregion job-options
                JobDefinition.Define("conf.sched", Queue, 3, (p, ctx) => Report(ctx, "sched", p)),
                // #region schedule
                JobDefinition.Define("conf.register_sched", Queue, 3, async (p, ctx) =>
                {
                    var probe = p?["probe"]?.GetValue<string>();
                    var res = await ctx.RegisterScheduleAsync(name: "conf-sched-" + Lang + "-" + probe, queue: Queue, jobType: "conf.sched", every: "3 seconds", payload: new { probe });
                    return await Report(ctx, "register_sched", p, new() { ["id"] = res?["id"]?.GetValue<string>() });
                }),
                // #endregion schedule
                // #region rate-limit
                JobDefinition.Define("conf.ratelimit", Queue, 3, async (p, ctx) =>
                {
                    var probe = p?["probe"]?.GetValue<string>();
                    var key = "rl-" + probe;
                    var r1 = await ctx.RateLimitAsync(key, 2, 60000);
                    var r2 = await ctx.RateLimitAsync(key, 2, 60000);
                    var r3 = await ctx.RateLimitAsync(key, 2, 60000);
                    return await Report(ctx, "ratelimit", p, new()
                    {
                        ["allowed1"] = r1.Allowed, ["allowed2"] = r2.Allowed, ["allowed3"] = r3.Allowed, ["retry3"] = r3.RetryAfterMs,
                    });
                }),
                // #endregion rate-limit
                JobDefinition.Define("conf.batchmember", Queue, 0, (p, ctx) =>
                {
                    if (p?["fail"]?.GetValue<bool>() == true) throw new InvalidOperationException("batch member failed on purpose");
                    return Task.FromResult<object?>(new Dictionary<string, object?> { ["n"] = Num(p?["n"]) });
                }),
                // #region batch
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
                // #endregion batch
                // #region client-reads
                JobDefinition.Define("conf.wfclient", Queue, 3, async (p, ctx) =>
                {
                    var probe = p?["probe"]?.GetValue<string>();
                    var wf = p!["wf_id"]!.GetValue<string>();
                    var doubled = await ctx.QueryWorkflowAsync(wf, "doubled");
                    var run = await ctx.DescribeWorkflowAsync(wf);
                    var events = await ctx.WorkflowHistoryAsync(wf);
                    var changed = await ctx.UpsertWorkflowAttributesAsync(wf, set: new() { ["conf_tag"] = probe });
                    await ctx.SignalWorkflowAsync(wf, "release", new { by = probe });
                    var result = await ctx.WorkflowResultAsync(wf, waitMs: 20000);
                    return await Report(ctx, "wfclient", p, new()
                    {
                        ["doubled"] = doubled, ["status"] = run?["status"]?.DeepClone(), ["closed"] = run?["closed"]?.DeepClone(),
                        ["events"] = events.Count, ["tag"] = changed?["attributes"]?["conf_tag"]?.DeepClone(),
                        ["result_status"] = result?["status"]?.DeepClone(), ["result_closed"] = result?["closed"]?.DeepClone(),
                    });
                }),
                // #endregion client-reads
                // #region wf-update-client
                JobDefinition.Define("conf.wfupdate", Queue, 3, async (p, ctx) =>
                {
                    var outcome = await ctx.UpdateWorkflowAsync(p!["wf_id"]!.GetValue<string>(), "echo", new { v = p?["probe"]?.GetValue<string>() }, waitMs: 10000);
                    return await Report(ctx, "wfupdate", p, new()
                    {
                        ["status"] = outcome?["status"]?.DeepClone(), ["got"] = outcome?["result"]?["got"]?.DeepClone(),
                    });
                }),
                // #endregion wf-update-client
                uniqueSlowJob,
                // #region job-unique-mode
                JobDefinition.Define("conf.produce_unique", Queue, 3, async (p, ctx) =>
                {
                    var probe = p?["probe"]?.GetValue<string>();
                    var key = "um-" + probe;
                    await ctx.EnqueueAsync(uniqueSlowJob, new { probe, n = 1 }, new EnqueueOptions(UniqueKey: key, UniqueMode: "until_executed"));
                    await ctx.EnqueueAsync(uniqueSlowJob, new { probe, n = 2 }, new EnqueueOptions(UniqueKey: key, UniqueMode: "until_executed"));
                    return await Report(ctx, "produce_unique", p);
                }),
                // #endregion job-unique-mode
                JobDefinition.Define("conf.reenqueue_unique", Queue, 3, async (p, ctx) =>
                {
                    var probe = p?["probe"]?.GetValue<string>();
                    var key = "um-" + probe;
                    await ctx.EnqueueAsync(uniqueSlowJob, new { probe, n = 3 }, new EnqueueOptions(UniqueKey: key, UniqueMode: "until_executed"));
                    return await Report(ctx, "reenqueue_unique", p);
                }),
                JobDefinition.Define("conf.mw", Queue, 3, (p, ctx) =>
                {
                    Traces.Add(ctx.Task.Id, "handler");
                    return Task.FromResult<object?>(new Dictionary<string, object?> { ["x"] = 1 });
                }),
                JobDefinition.Define("conf.mw_skip", Queue, 3, async (p, ctx) =>
                {
                    await Report(ctx, "mw_skip_ran", p); // must never run: M2 does not call next
                    return new Dictionary<string, object?> { ["ran"] = true };
                }),
                JobDefinition.Define("conf.slow", Queue, 3, async (p, ctx) =>
                {
                    await Task.Delay((int)(p?["ms"] == null ? 2500 : Num(p["ms"])));
                    return await Report(ctx, "slow", p);
                }),
            };

            static Task<object?> Ok(JsonNode? i, ExecutionContext c) => Task.FromResult<object?>(new { ok = true });
            static async Task<object?> Branch(JsonNode? i, ExecutionContext c)
            {
                var start = NowMs();
                await Task.Delay(1500);
                return new { start_ms = start, end_ms = NowMs() };
            }
            static async Task<object?> Timed(JsonNode? i, ExecutionContext c)
            {
                var start = NowMs();
                await Task.Delay(300);
                return new { start_ms = start, end_ms = NowMs() };
            }
            static Task<object?> Declined(JsonNode? i, ExecutionContext c) => throw new CardDeclined("card declined");
            // #region wf-heartbeat-activity
            static async Task<object?> Beating(JsonNode? i, ExecutionContext ctx)
            {
                // Attempt 1 never beats and is timed out by heartbeat_ms; attempt 2 beats and finishes.
                if (ctx.Attempt == 1)
                {
                    await Task.Delay(6000);
                    return new { attempt = ctx.Attempt };
                }
                for (var n = 0; n < 10; n++)
                {
                    await ctx.HeartbeatAsync();
                    await Task.Delay(200);
                }
                return new { attempt = ctx.Attempt };
            }
            // #endregion wf-heartbeat-activity
            static async Task<object?> Sleepy(JsonNode? i, ExecutionContext c)
            {
                await Task.Delay(4000);
                return new { ok = true };
            }
            static Task<object?> Check(JsonNode? i, ExecutionContext c) => Task.FromResult<object?>(new { go = false, yes = true });
            static Task<object?> Pre(JsonNode? i, ExecutionContext c) => Task.FromResult<object?>(new { x = 5 });
            static Task<object?> Count(JsonNode? i, ExecutionContext c)
            {
                var n = Num(i?["n"]) + 1;
                return Task.FromResult<object?>(new { n, more = n < 3 });
            }
            static Task<object?> ReleaseHold(JsonNode? i, ExecutionContext c) => Task.FromResult<object?>(new { released_hold = i?.DeepClone() });
            static Task<object?> Charge(JsonNode? i, ExecutionContext c) => throw new NonRetryableException("card declined");
            // #region wf-scope-activity
            static async Task<object?> LongStep(JsonNode? i, ExecutionContext ctx)
            {
                // Runs until its scope is cancelled: ctx.HeartbeatAsync() answers true once a cancel was asked for.
                for (var n = 0; n < 150; n++)
                {
                    if (await ctx.HeartbeatAsync()) return new { stopped = true };
                    await Task.Delay(200);
                }
                return new { stopped = false };
            }
            // #endregion wf-scope-activity
            // #region wf-update-handler
            static Task<object?> Rename(JsonNode? i, ExecutionContext c) => Task.FromResult<object?>(new { renamed = i?["name"]?.DeepClone() });
            // #endregion wf-update-handler
            var workflows = new List<WorkflowBlueprint>
            {
                // #region wf-steps
                Wf("steps")
                    .Step("a", (i, ctx) => Task.FromResult<object?>(new { doubled = Num(i?["x"]) * 2, tenant = ctx.Context.GetValueOrDefault("tenant_id")?.GetValue<string>() }),
                        input: new { x = Dsl.Input("x") })
                    .Step("b", (i, ctx) => Task.FromResult<object?>(new { plus_one = Num(i?["v"]) + 1 }), input: new { v = Dsl.Output("a", "doubled") }),
                // #endregion wf-steps
                // #region wf-retry
                Wf("retry").Step("flaky", (i, ctx) =>
                {
                    var calls = ctx.Attempt; // the engine retries the step: its attempt number counts the calls
                    if (calls < 3) throw new InvalidOperationException($"flaky call {calls}");
                    return Task.FromResult<object?>(new { calls });
                }, retry: Dsl.RetryPolicy(attempts: 3, initialMs: 100)),
                // #endregion wf-retry
                // #region wf-saga
                Wf("saga")
                    .Step("reserve", (i, ctx) => Task.FromResult<object?>(new { reservation = "res-" + i?["probe"]?.GetValue<string>() }), input: new { probe = Dsl.Input("probe") },
                        compensate: Dsl.Compensation((i, ctx) => Task.FromResult<object?>(new { released = i }), Dsl.Output("reserve", "reservation")))
                    .Step("charge", (i, ctx) => throw new NonRetryableException("card declined")),
                // #endregion wf-saga
                // #region wf-parallel
                Wf("parallel")
                    .Parallel(b => b.Step("p1", (i, c) => Task.FromResult<object?>(new { v = 1 })).Step("p2", (i, c) => Task.FromResult<object?>(new { v = 2 })))
                    .Step("join", (i, ctx) => Task.FromResult<object?>(new { sum = Num(i?["a"]) + Num(i?["b"]) }), input: new { a = Dsl.Output("p1", "v"), b = Dsl.Output("p2", "v") }),
                // #endregion wf-parallel
                // #region wf-signal
                Wf("signal")
                    .Step("before", (i, c) => Task.FromResult<object?>(new { ok = true }))
                    .WaitFor("approval", "approve", 60000)
                    .Step("after", (i, c) => Task.FromResult<object?>(new { approved_by = i?["by"]?.GetValue<string>() }), input: new { by = Dsl.Output("approval", "by") }),
                // #endregion wf-signal
                // #region wf-timer
                Wf("timer").Timer("pause", 3000).Step("after", (i, c) => Task.FromResult<object?>(new { now_ms = NowMs() })),
                // #endregion wf-timer
                Wf("resume")
                    .Step("first", (i, ctx) => Task.FromResult<object?>(new { attempt = ctx.Attempt, pid = Environment.ProcessId }))
                    .Step("slow", async (i, ctx) =>
                    {
                        if (ctx.Attempt == 1) await Task.Delay(60000);
                        return new { attempt = ctx.Attempt };
                    }, retry: Dsl.RetryPolicy(attempts: 3, initialMs: 100)),
                Wf("overlap").Parallel(b => b.Step("s1", Branch).Step("s2", Branch)),
                // #region wf-query
                Wf("query")
                    .Step("a", (i, c) => Task.FromResult<object?>(new { doubled = Num(i?["x"]) * 2 }), input: new { x = Dsl.Input("x") })
                    .WaitFor("hold", "release", 60000)
                    .Step("b", Ok)
                    .Query("doubled", Dsl.Output("a", "doubled"))
                    .Query("who", Dsl.Input("who"))
                    .Query("released_by", Dsl.Output("hold", "by")),
                // #endregion wf-query
                Wf("blueprint")
                    .Step("first", Ok, retry: Dsl.RetryPolicy(attempts: 2, initialMs: 100))
                    .Parallel(b => b.Step("left", Ok).Step("right", Ok))
                    .WaitFor("gate", "go", 60000)
                    .Step("last", Ok),
                // #region wf-after
                Wf("after").Parallel(b => b.Step("a1", Timed).Step("a2", Timed, after: new[] { "a1" })),
                // #endregion wf-after
                // #region wf-non-retryable
                Wf("nonretry").Step("decline", Declined, retry: Dsl.RetryPolicy(attempts: 5, initialMs: 10, nonRetryable: new[] { "CardDeclined" })),
                // #endregion wf-non-retryable
                // #region wf-heartbeat
                Wf("heartbeat").Step("beat", Beating, heartbeatMs: 2500, retry: Dsl.RetryPolicy(attempts: 2, initialMs: 10)),
                // #endregion wf-heartbeat
                // #region wf-timeout
                Dsl.Workflow($"conf-deadline-{Lang}", timeoutMs: 1500, taskQueue: WfQueue).Step("slow", Sleepy),
                // #endregion wf-timeout
                // #region wf-only-if
                Wf("cond").Step("check", Check).Step("skipped", Ok, onlyIf: Dsl.Output("check", "go")).Step("ran", Ok, onlyIf: Dsl.Output("check", "yes")),
                // #endregion wf-only-if
                // #region wf-child
                Wf("parent").Step("pre", Pre).Child("kid", $"conf-steps-{Lang}", input: new { x = Dsl.Output("pre", "x") }),
                // #endregion wf-child
                // #region wf-continue-as-new
                Wf("loop").Step("count", Count, input: new { n = Dsl.Input("n") })
                    .ContinueAsNew(input: new { n = Dsl.Output("count", "n") }, onlyIf: Dsl.Output("count", "more")),
                // #endregion wf-continue-as-new
                // #region wf-wait-compensation
                Wf("waitsaga").Timer("hold", 300, compensate: Dsl.Compensation(ReleaseHold, Dsl.Output("hold"))).Step("charge", Charge),
                // #endregion wf-wait-compensation
                // #region wf-scope
                Wf("scoped").Scope("optional", s => s.Step("long", LongStep, heartbeatMs: 5000)).Step("after", Ok),
                Wf("shield").Step("charge", Charge).Scope("cleanup", s => s.Step("tidy", Ok), nonCancellable: true),
                // #endregion wf-scope
                // #region wf-update
                Wf("upd").WaitFor("hold", "go", 60000)
                    .Update("rename", Rename, validate: Dsl.UpdateInput("name"), message: "name is required")
                    .Update("echo", result: new { got = Dsl.UpdateInput() }),
                // #endregion wf-update
                // #region wf-change-gate
                Wf("gated").Change("fmt", max: 2)
                    .Step("old_way", Ok, gate: Dsl.Gate("fmt", max: 1))
                    .Step("new_way", Ok, gate: Dsl.Gate("fmt", min: 2)),
                // #endregion wf-change-gate
            };

            // #region worker
            var client = new JoobQClient(Env("JOOBQ_GATEWAY_URL"), Env("JOOBQ_SDK_TOKEN"));
            var worker = new JoobQWorker(client, WorkerId, new[] { Queue, WfQueue }) { Concurrency = 8 };
            foreach (var j in jobs) worker.Register(j);
            foreach (var w in workflows) worker.Register(w);
            SuiteSettings(client, worker); // test suite only: lease TTL, service name, middleware
            await worker.RunAsync();
            // #endregion worker
        }
    }
}
