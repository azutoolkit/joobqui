// Java conformance worker (script/sdk-conformance, templates/sdks/CONTRACT.md).
import io.joobq.JoobQClient;
import io.joobq.JoobQClient.BatchCreated;
import io.joobq.JoobQClient.BatchJob;
import io.joobq.JoobQClient.BatchOptions;
import io.joobq.JoobQClient.BatchStatus;
import io.joobq.JoobQClient.ChildOptions;
import io.joobq.JoobQClient.ContinueAsNewOptions;
import io.joobq.JoobQClient.DSL;
import io.joobq.JoobQClient.EnqueueOptions;
import io.joobq.JoobQClient.ExecutionContext;
import io.joobq.JoobQClient.JobDefinition;
import io.joobq.JoobQClient.JoobQWorker;
import io.joobq.JoobQClient.Middleware;
import io.joobq.JoobQClient.NonRetryableException;
import io.joobq.JoobQClient.RateLimitResult;
import io.joobq.JoobQClient.ScheduleOptions;
import io.joobq.JoobQClient.ScopeOptions;
import io.joobq.JoobQClient.StepOptions;
import io.joobq.JoobQClient.UpdateOptions;
import io.joobq.JoobQClient.WaitOptions;
import io.joobq.JoobQClient.WorkflowBlueprint;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

public final class Worker {
    /** The application's container: what every handler must receive. */
    static final class App {
        final String marker = System.getenv("CONF_APP_MARKER");
        private final Map<String, Integer> calls = new HashMap<>();
        private final Map<String, List<String>> traces = new HashMap<>(); // worker_middleware: task id -> what ran, in order

        synchronized int count(String key) {
            return calls.merge(key, 1, Integer::sum);
        }

        synchronized List<String> trace(String taskId, String mark) {
            List<String> marks = traces.computeIfAbsent(taskId, k -> new ArrayList<>());
            marks.add(mark);
            return new ArrayList<>(marks);
        }

        synchronized List<String> traceOf(String taskId) {
            return new ArrayList<>(traces.getOrDefault(taskId, List.of()));
        }
    }

    static final String LANG = System.getenv("CONF_LANG");
    static final String QUEUE = System.getenv("CONF_QUEUE");
    static final String WF_QUEUE = System.getenv("CONF_WF_QUEUE");
    static final String RESULTS = System.getenv("CONF_RESULTS_QUEUE");

    @SuppressWarnings("unchecked")
    static Map<String, Object> m(Object o) {
        return (Map<String, Object>) o;
    }

    static long num(Object o) {
        return o instanceof Number n ? n.longValue() : 0;
    }

    static Object report(ExecutionContext<App> ctx, String scenario, Object payload, Map<String, Object> values) throws Exception {
        Map<String, Object> body = new LinkedHashMap<>();
        body.put("scenario", scenario);
        body.put("probe", m(payload).get("probe"));
        body.put("now_ms", System.currentTimeMillis());
        body.putAll(values);
        ctx.enqueueJob(RESULTS, "conf.result", body);
        return null;
    }

    static Map<String, Object> map(Object... kv) {
        Map<String, Object> out = new LinkedHashMap<>();
        for (int i = 0; i < kv.length; i += 2) out.put((String) kv[i], kv[i + 1]);
        return out;
    }

    static final List<String> MW_TASKS = List.of("conf.mw", "conf.mw_skip");

    // #region middleware
    /** Outer middleware: runs first, reports what ran inside it and the output it got back. */
    static final Middleware<App> M1 = (ctx, next) -> {
        if (!MW_TASKS.contains(ctx.getTask().name())) return next.call();
        String id = ctx.getTask().id();
        ctx.app().trace(id, "m1");
        Object out = next.call();
        report(ctx, "mw", ctx.getTask().payload(), map("trace", ctx.app().traceOf(id), "output", out));
        return out;
    };

    /** Inner middleware: wraps conf.mw's output; short-circuits conf.mw_skip without calling next. */
    static final Middleware<App> M2 = (ctx, next) -> {
        if (!MW_TASKS.contains(ctx.getTask().name())) return next.call();
        ctx.app().trace(ctx.getTask().id(), "m2");
        if (ctx.getTask().name().equals("conf.mw_skip")) return map("skipped", true);
        return map("wrapped", next.call());
    };
    // #endregion middleware

    static WorkflowBlueprint<App> wf(String kind) {
        return DSL.<App>workflow("conf-" + kind + "-" + LANG).taskQueue(WF_QUEUE);
    }

    static Object ok(Object i, JoobQClient.ExecutionContext<App> ctx) {
        return map("ok", true);
    }

    static Object branch(Object i, JoobQClient.ExecutionContext<App> ctx) throws Exception {
        long start = System.currentTimeMillis();
        Thread.sleep(1500);
        return map("start_ms", start, "end_ms", System.currentTimeMillis());
    }

    // #region wf-non-retryable-error
    /** A failure the {@code nonretry} workflow lists as non-retryable: the worker reports its simple class name. */
    static final class CardDeclined extends RuntimeException {
        CardDeclined(String message) {
            super(message);
        }
    }
    // #endregion wf-non-retryable-error

    static Object timed(Object i, JoobQClient.ExecutionContext<App> ctx) throws Exception {
        long start = System.currentTimeMillis();
        Thread.sleep(300);
        return map("start_ms", start, "end_ms", System.currentTimeMillis());
    }

    /** Fails for good: the saga and waitsaga workflows compensate after it. */
    static Object charge(Object i, JoobQClient.ExecutionContext<App> ctx) {
        throw new NonRetryableException("card declined");
    }

    static Object check(Object i, JoobQClient.ExecutionContext<App> ctx) {
        return map("go", false, "yes", true);
    }

    static Object pre(Object i, JoobQClient.ExecutionContext<App> ctx) {
        return map("x", 5);
    }

    static Object count(Object i, JoobQClient.ExecutionContext<App> ctx) {
        long n = num(m(i).get("n")) + 1;
        return map("n", n, "more", n < 3);
    }

    static Object releaseHold(Object i, JoobQClient.ExecutionContext<App> ctx) {
        return map("released_hold", i);
    }

    static Object declined(Object i, JoobQClient.ExecutionContext<App> ctx) {
        throw new CardDeclined("card declined");
    }

    // #region wf-heartbeat-activity
    /** Attempt 1 never beats and is timed out by heartbeat_ms; later attempts beat and finish. */
    static Object beating(Object i, JoobQClient.ExecutionContext<App> ctx) throws Exception {
        if (ctx.attempt() == 1) {
            Thread.sleep(6000);
            return map("attempt", ctx.attempt());
        }
        for (int n = 0; n < 10; n++) {
            ctx.heartbeat();
            Thread.sleep(200);
        }
        return map("attempt", ctx.attempt());
    }
    // #endregion wf-heartbeat-activity

    static Object sleepy(Object i, JoobQClient.ExecutionContext<App> ctx) throws Exception {
        Thread.sleep(4000);
        return map("ok", true);
    }

    // #region wf-scope-activity
    /** Runs until its scope is cancelled: ctx.heartbeat() answers true once a cancel was asked for. */
    static Object longStep(Object i, JoobQClient.ExecutionContext<App> ctx) throws Exception {
        for (int n = 0; n < 150; n++) {
            if (ctx.heartbeat()) return map("stopped", true);
            Thread.sleep(200);
        }
        return map("stopped", false);
    }
    // #endregion wf-scope-activity

    // #region wf-update-handler
    static Object rename(Object i, JoobQClient.ExecutionContext<App> ctx) {
        return map("renamed", m(i).get("name"));
    }
    // #endregion wf-update-handler

    public static void main(String[] args) throws Exception {
        // #region job-sealed
        JobDefinition<App> sealed = JobDefinition.<App>of("conf.sealed", QUEUE, 3, (p, ctx) -> {
            byte[] sum = MessageDigest.getInstance("SHA-256").digest(((String) m(p).get("card_number")).getBytes(StandardCharsets.UTF_8));
            StringBuilder hex = new StringBuilder();
            for (byte b : sum) hex.append(String.format("%02x", b));
            return report(ctx, "sealed", p, map("card_sha256", hex.toString(), "enqueued_before_ms", m(p).get("enqueued_before_ms")));
        }).encryptedFields("card_number");
        // #endregion job-sealed
        JobDefinition<App> runat = JobDefinition.<App>of("conf.runat", QUEUE, 3, (p, ctx) ->
            report(ctx, "runat", p, map("enqueued_before_ms", m(p).get("enqueued_before_ms"))));
        JobDefinition<App> opt = JobDefinition.<App>of("conf.opt", QUEUE, 3, (p, ctx) ->
            report(ctx, "opt", p, map("tag", m(p).get("tag"))));
        JobDefinition<App> sched = JobDefinition.<App>of("conf.sched", QUEUE, 3, (p, ctx) ->
            report(ctx, "sched", p, Map.of()));
        JobDefinition<App> uniqueslow = JobDefinition.<App>of("conf.uniqueslow", QUEUE, 3, (p, ctx) -> {
            Thread.sleep(2000);
            return report(ctx, "uniqueslow", p, map("n", m(p).get("n")));
        });
        JobDefinition<App> batchmember = JobDefinition.<App>of("conf.batchmember", QUEUE, 0, (p, ctx) -> {
            if (Boolean.TRUE.equals(m(p).get("fail"))) throw new RuntimeException("batch member failed on purpose");
            return map("n", m(p).get("n"));
        });
        JobDefinition<App> batchdone = JobDefinition.<App>of("conf.batchdone", QUEUE, 3, (p, ctx) -> {
            Map<String, Object> batch = m(m(p).get("batch")); // {id, kind, total, succeeded, failed}
            BatchStatus status = ctx.getBatch((String) batch.get("id"));
            return report(ctx, "batchdone", p, map("kind", batch.get("kind"), "total", batch.get("total"),
                "succeeded", batch.get("succeeded"), "failed", batch.get("failed"), "status", status.status()));
        });
        List<JobDefinition<App>> jobs = List.of(
            // #region job-define
            JobDefinition.<App>of("conf.context", QUEUE, 3, (p, ctx) ->
                report(ctx, "context", p, map("app_marker", ctx.app().marker, "tenant", ctx.context().get("tenant_id"), "x", m(p).get("x")))),
            // #endregion job-define
            // #region job-retry
            JobDefinition.<App>of("conf.retry", QUEUE, 3, (p, ctx) -> {
                if (ctx.attempt() < 3) throw new IllegalStateException("transient failure on attempt " + ctx.attempt());
                return report(ctx, "retry", p, map("attempt", ctx.attempt()));
            }),
            JobDefinition.<App>of("conf.dead", QUEUE, 3, (p, ctx) -> {
                report(ctx, "dead_attempt", p, Map.of());
                throw new NonRetryableException("permanent failure " + m(p).get("probe"));
            }),
            // #endregion job-retry
            JobDefinition.<App>of("conf.exhaust", QUEUE, 1, (p, ctx) -> {
                throw new IllegalStateException("always failing " + m(p).get("probe"));
            }),
            sealed,
            // #region job-delay
            JobDefinition.<App>of("conf.produce", QUEUE, 3, (p, ctx) -> {
                long before = System.currentTimeMillis(); // before the call: the gateway counts the delay from when it receives it
                String jid = ctx.enqueue(sealed, map("probe", m(p).get("probe"), "card_number", m(p).get("card_number"), "enqueued_before_ms", before), EnqueueOptions.delay(1500));
                return report(ctx, "produce", p, map("jid", jid));
            }),
            // #endregion job-delay
            runat,
            // #region job-run-at
            JobDefinition.<App>of("conf.produce_runat", QUEUE, 3, (p, ctx) -> {
                long before = System.currentTimeMillis(); // before the call: the gateway schedules at the absolute run_at_ms
                String jid = ctx.enqueue(runat, map("probe", m(p).get("probe"), "enqueued_before_ms", before), new EnqueueOptions().runAtMs(before + 1500));
                return report(ctx, "produce_runat", p, map("jid", jid));
            }),
            // #endregion job-run-at
            opt,
            // #region job-options
            JobDefinition.<App>of("conf.produce_options", QUEUE, 3, (p, ctx) -> {
                String key = "optkey-" + m(p).get("probe");
                ctx.enqueue(opt, map("probe", m(p).get("probe"), "tag", "first"), new EnqueueOptions().expiresMs(3600000).timeoutMs(60000).uniqueKey(key).uniqueTtlMs(60000));
                ctx.enqueue(opt, map("probe", m(p).get("probe"), "tag", "second"), new EnqueueOptions().uniqueKey(key).uniqueTtlMs(60000));
                return report(ctx, "produce_options", p, Map.of());
            }),
            // #endregion job-options
            sched,
            // #region schedule
            JobDefinition.<App>of("conf.register_sched", QUEUE, 3, (p, ctx) -> {
                String probe = (String) m(p).get("probe");
                Map<String, Object> res = ctx.registerSchedule("conf-sched-" + LANG + "-" + probe, "conf.sched", QUEUE,
                    ScheduleOptions.every("3 seconds").payload(map("probe", probe)));
                return report(ctx, "register_sched", p, map("id", res.get("id")));
            }),
            // #endregion schedule
            // #region rate-limit
            JobDefinition.<App>of("conf.ratelimit", QUEUE, 3, (p, ctx) -> {
                String key = "rl-" + m(p).get("probe");
                RateLimitResult r1 = ctx.rateLimit(key, 2, 60000);
                RateLimitResult r2 = ctx.rateLimit(key, 2, 60000);
                RateLimitResult r3 = ctx.rateLimit(key, 2, 60000);
                return report(ctx, "ratelimit", p, map("allowed1", r1.allowed(), "allowed2", r2.allowed(),
                    "allowed3", r3.allowed(), "retry3", r3.retryAfterMs()));
            }),
            // #endregion rate-limit
            batchmember,
            batchdone,
            // #region batch
            JobDefinition.<App>of("conf.produce_batch", QUEUE, 3, (p, ctx) -> {
                Object probe = m(p).get("probe");
                List<BatchJob> members = new ArrayList<>();
                for (int n = 1; n <= 3; n++) members.add(BatchJob.of(batchmember, map("probe", probe, "n", n, "fail", n == 3)));
                BatchJob done = BatchJob.of(batchdone, map("probe", probe));
                BatchCreated res = ctx.createBatch(members, new BatchOptions().onComplete(done).onFailure(done)
                    .description("conformance " + probe));
                return report(ctx, "produce_batch", p, map("batch_id", res.batchId(), "total", res.total()));
            }),
            // #endregion batch
            // #region client-reads
            JobDefinition.<App>of("conf.wfclient", QUEUE, 3, (p, ctx) -> {
                String wfId = (String) m(p).get("wf_id");
                Object doubled = ctx.queryWorkflow(wfId, "doubled");
                Map<String, Object> run = ctx.describeWorkflow(wfId);
                List<Map<String, Object>> events = ctx.workflowHistory(wfId);
                Map<String, Object> changed = ctx.upsertWorkflowAttributes(wfId, map("conf_tag", m(p).get("probe")), null);
                ctx.signalWorkflow(wfId, "release", map("by", m(p).get("probe")));
                Map<String, Object> result = ctx.workflowResult(wfId, 20_000);
                Object attrs = changed.get("attributes");
                return report(ctx, "wfclient", p, map("doubled", doubled, "status", run.get("status"), "closed", run.get("closed"),
                    "events", events.size(), "tag", attrs instanceof Map<?, ?> a ? a.get("conf_tag") : null,
                    "result_status", result.get("status"), "result_closed", result.get("closed")));
            }),
            // #endregion client-reads
            // #region wf-update-client
            JobDefinition.<App>of("conf.wfupdate", QUEUE, 3, (p, ctx) -> {
                Map<String, Object> outcome = ctx.updateWorkflow((String) m(p).get("wf_id"), "echo", map("v", m(p).get("probe")), null, 10_000L);
                Object result = outcome.get("result");
                return report(ctx, "wfupdate", p, map("status", outcome.get("status"),
                    "got", result instanceof Map<?, ?> r ? r.get("got") : null));
            }),
            // #endregion wf-update-client
            uniqueslow,
            // #region job-unique-mode
            JobDefinition.<App>of("conf.produce_unique", QUEUE, 3, (p, ctx) -> {
                String key = "um-" + m(p).get("probe");
                ctx.enqueue(uniqueslow, map("probe", m(p).get("probe"), "n", 1), new EnqueueOptions().uniqueKey(key).uniqueMode("until_executed"));
                ctx.enqueue(uniqueslow, map("probe", m(p).get("probe"), "n", 2), new EnqueueOptions().uniqueKey(key).uniqueMode("until_executed"));
                return report(ctx, "produce_unique", p, Map.of());
            }),
            // #endregion job-unique-mode
            JobDefinition.<App>of("conf.reenqueue_unique", QUEUE, 3, (p, ctx) -> {
                String key = "um-" + m(p).get("probe");
                ctx.enqueue(uniqueslow, map("probe", m(p).get("probe"), "n", 3), new EnqueueOptions().uniqueKey(key).uniqueMode("until_executed"));
                return report(ctx, "reenqueue_unique", p, Map.of());
            }),
            JobDefinition.<App>of("conf.mw", QUEUE, 3, (p, ctx) -> {
                ctx.app().trace(ctx.getTask().id(), "handler");
                return map("x", 1);
            }),
            JobDefinition.<App>of("conf.mw_skip", QUEUE, 3, (p, ctx) -> {
                report(ctx, "mw_skip_ran", p, Map.of()); // must never run: M2 does not call next
                return map("ran", true);
            }),
            JobDefinition.<App>of("conf.slow", QUEUE, 3, (p, ctx) -> {
                Thread.sleep(m(p).get("ms") == null ? 2500 : num(m(p).get("ms")));
                return report(ctx, "slow", p, Map.of());
            }));

        List<WorkflowBlueprint<App>> workflows = List.of(
            // #region wf-steps
            wf("steps")
                .step("a", (i, ctx) -> map("doubled", num(m(i).get("x")) * 2, "marker", ctx.app().marker, "tenant", ctx.context().get("tenant_id")),
                    StepOptions.input(map("x", DSL.input("x"))))
                .step("b", (i, ctx) -> map("plus_one", num(m(i).get("v")) + 1), StepOptions.input(map("v", DSL.output("a", "doubled")))),
            // #endregion wf-steps
            // #region wf-retry
            wf("retry").step("flaky", (i, ctx) -> {
                long calls = ctx.attempt(); // the engine retries the step: its attempt number counts the calls
                if (calls < 3) throw new IllegalStateException("flaky call " + calls);
                return map("calls", calls);
            }, StepOptions.<App>none().retry(DSL.retryPolicy(3, 100, 2.0, 1000))),
            // #endregion wf-retry
            // #region wf-saga
            wf("saga")
                .step("reserve", (i, ctx) -> map("reservation", "res-" + m(i).get("probe")),
                    StepOptions.<App>input(map("probe", DSL.input("probe")))
                        .compensate(DSL.compensation((i, ctx) -> map("released", i), DSL.output("reserve", "reservation"))))
                .step("charge", Worker::charge),
            // #endregion wf-saga
            // #region wf-parallel
            wf("parallel")
                .parallel(b -> b.step("p1", (i, ctx) -> map("v", 1)).step("p2", (i, ctx) -> map("v", 2)))
                .step("join", (i, ctx) -> map("sum", num(m(i).get("a")) + num(m(i).get("b"))),
                    StepOptions.input(map("a", DSL.output("p1", "v"), "b", DSL.output("p2", "v")))),
            // #endregion wf-parallel
            // #region wf-signal
            wf("signal")
                .step("before", (i, ctx) -> map("ok", true))
                .waitFor("approval", "approve", 60_000)
                .step("after", (i, ctx) -> map("approved_by", m(i).get("by")), StepOptions.input(map("by", DSL.output("approval", "by")))),
            // #endregion wf-signal
            // #region wf-timer
            wf("timer").timer("pause", 3000).step("after", (i, ctx) -> map("now_ms", System.currentTimeMillis())),
            // #endregion wf-timer
            wf("resume")
                .step("first", (i, ctx) -> map("attempt", ctx.attempt(), "pid", ProcessHandle.current().pid()))
                .step("slow", (i, ctx) -> {
                    if (ctx.attempt() == 1) Thread.sleep(60_000);
                    return map("attempt", ctx.attempt());
                }, StepOptions.<App>none().retry(DSL.retryPolicy(3, 100, 2.0, 1000))),
            wf("overlap").parallel(b -> b.step("s1", Worker::branch).step("s2", Worker::branch)),
            // #region wf-query
            wf("query")
                .step("a", (i, ctx) -> map("doubled", num(m(i).get("x")) * 2), StepOptions.input(map("x", DSL.input("x"))))
                .waitFor("hold", "release", 60_000)
                .step("b", Worker::ok)
                .query("doubled", DSL.output("a", "doubled"))
                .query("who", DSL.input("who"))
                .query("released_by", DSL.output("hold", "by")),
            // #endregion wf-query
            wf("blueprint")
                .step("first", Worker::ok, StepOptions.<App>none().retry(DSL.retryPolicy(2, 100, 2.0, 1000)))
                .parallel(b -> b.step("left", Worker::ok).step("right", Worker::ok))
                .waitFor("gate", "go", 60_000)
                .step("last", Worker::ok),
            // #region wf-after
            wf("after").parallel(b -> b.step("a1", Worker::timed).step("a2", Worker::timed, StepOptions.<App>none().after("a1"))),
            // #endregion wf-after
            // #region wf-non-retryable
            wf("nonretry").step("decline", Worker::declined,
                StepOptions.<App>none().retry(DSL.retryPolicy(5, 10, 2.0, 30_000, List.of("CardDeclined")))),
            // #endregion wf-non-retryable
            // #region wf-heartbeat
            wf("heartbeat").step("beat", Worker::beating,
                StepOptions.<App>none().heartbeatMs(2500).retry(DSL.retryPolicy(2, 10, 2.0, 30_000))),
            // #endregion wf-heartbeat
            // #region wf-timeout
            wf("deadline").timeoutMs(1500).step("slow", Worker::sleepy),
            // #endregion wf-timeout
            // #region wf-only-if
            wf("cond").step("check", Worker::check)
                .step("skipped", Worker::ok, StepOptions.<App>none().onlyIf(DSL.output("check", "go")))
                .step("ran", Worker::ok, StepOptions.<App>none().onlyIf(DSL.output("check", "yes"))),
            // #endregion wf-only-if
            // #region wf-child
            wf("parent").step("pre", Worker::pre)
                .child("kid", "conf-steps-" + LANG, ChildOptions.input(map("x", DSL.output("pre", "x")))),
            // #endregion wf-child
            // #region wf-continue-as-new
            wf("loop").step("count", Worker::count, StepOptions.input(map("n", DSL.input("n"))))
                .continueAsNew(ContinueAsNewOptions.input(map("n", DSL.output("count", "n"))).onlyIf(DSL.output("count", "more"))),
            // #endregion wf-continue-as-new
            // #region wf-wait-compensation
            wf("waitsaga")
                .timer("hold", 300, WaitOptions.<App>none().compensate(DSL.compensation(Worker::releaseHold, DSL.output("hold"))))
                .step("charge", Worker::charge),
            // #endregion wf-wait-compensation
            // #region wf-scope
            wf("scoped").scope("optional", s -> s.step("long", Worker::longStep, StepOptions.<App>none().heartbeatMs(5000)))
                .step("after", Worker::ok),
            wf("shield").step("charge", Worker::charge)
                .scope("cleanup", s -> s.step("tidy", Worker::ok), ScopeOptions.none().nonCancellable()),
            // #endregion wf-scope
            // #region wf-update
            wf("upd").waitFor("hold", "go", 60_000)
                .update("rename", UpdateOptions.<App>handler(Worker::rename).validate(DSL.updateInput("name")).message("name is required"))
                .update("echo", UpdateOptions.<App>none().result(map("got", DSL.updateInput()))),
            // #endregion wf-update
            // #region wf-change-gate
            wf("gated").change("fmt", 0, 2)
                .step("old_way", Worker::ok, StepOptions.<App>none().gate(DSL.gate("fmt", null, 1)))
                .step("new_way", Worker::ok, StepOptions.<App>none().gate(DSL.gate("fmt", 2, null))));
            // #endregion wf-change-gate

        // #region worker
        JoobQClient client = new JoobQClient(System.getenv("JOOBQ_GATEWAY_URL"), System.getenv("JOOBQ_SDK_TOKEN"));
        client.serviceName = "conformance-" + LANG;
        String ttl = System.getenv("CONF_LEASE_TTL_MS");
        JoobQWorker<App> worker = new JoobQWorker<>(client, System.getenv("CONF_WORKER_ID"), List.of(QUEUE, WF_QUEUE), new App())
            .concurrency(8).leaseTtlMs(ttl == null ? 30_000 : Long.parseLong(ttl));
        jobs.forEach(worker::register);
        workflows.forEach(worker::register);
        worker.use(M1).use(M2); // first registered = outermost
        worker.run();
        // #endregion worker
    }
}
