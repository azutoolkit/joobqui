// Java conformance worker (script/sdk-conformance, templates/sdks/CONTRACT.md).
import io.joobq.JoobQClient;
import io.joobq.JoobQClient.DSL;
import io.joobq.JoobQClient.EnqueueOptions;
import io.joobq.JoobQClient.ExecutionContext;
import io.joobq.JoobQClient.JobDefinition;
import io.joobq.JoobQClient.JoobQWorker;
import io.joobq.JoobQClient.NonRetryableException;
import io.joobq.JoobQClient.StepOptions;
import io.joobq.JoobQClient.WorkflowBlueprint;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

public final class Worker {
    /** The application's container: what every handler must receive. */
    static final class App {
        final String marker = System.getenv("CONF_APP_MARKER");
        private final Map<String, Integer> calls = new HashMap<>();

        synchronized int count(String key) {
            return calls.merge(key, 1, Integer::sum);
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

    static WorkflowBlueprint<App> wf(String kind) {
        return DSL.<App>workflow("conf-" + kind + "-" + LANG).taskQueue(WF_QUEUE);
    }

    public static void main(String[] args) throws Exception {
        JobDefinition<App> sealed = JobDefinition.<App>of("conf.sealed", QUEUE, 3, (p, ctx) -> {
            byte[] sum = MessageDigest.getInstance("SHA-256").digest(((String) m(p).get("card_number")).getBytes(StandardCharsets.UTF_8));
            StringBuilder hex = new StringBuilder();
            for (byte b : sum) hex.append(String.format("%02x", b));
            return report(ctx, "sealed", p, map("card_sha256", hex.toString()));
        }).encryptedFields("card_number");
        List<JobDefinition<App>> jobs = List.of(
            JobDefinition.<App>of("conf.context", QUEUE, 3, (p, ctx) ->
                report(ctx, "context", p, map("app_marker", ctx.app().marker, "tenant", ctx.context().get("tenant_id"), "x", m(p).get("x")))),
            JobDefinition.<App>of("conf.retry", QUEUE, 3, (p, ctx) -> {
                if (ctx.attempt() < 3) throw new IllegalStateException("transient failure on attempt " + ctx.attempt());
                return report(ctx, "retry", p, map("attempt", ctx.attempt()));
            }),
            JobDefinition.<App>of("conf.dead", QUEUE, 3, (p, ctx) -> {
                report(ctx, "dead_attempt", p, Map.of());
                throw new NonRetryableException("permanent failure " + m(p).get("probe"));
            }),
            JobDefinition.<App>of("conf.exhaust", QUEUE, 1, (p, ctx) -> {
                throw new IllegalStateException("always failing " + m(p).get("probe"));
            }),
            sealed,
            JobDefinition.<App>of("conf.produce", QUEUE, 3, (p, ctx) -> {
                String jid = ctx.enqueue(sealed, map("probe", m(p).get("probe"), "card_number", m(p).get("card_number")), EnqueueOptions.delay(1500));
                return report(ctx, "produce", p, map("jid", jid));
            }),
            JobDefinition.<App>of("conf.slow", QUEUE, 3, (p, ctx) -> {
                Thread.sleep(m(p).get("ms") == null ? 2500 : num(m(p).get("ms")));
                return report(ctx, "slow", p, Map.of());
            }));

        List<WorkflowBlueprint<App>> workflows = List.of(
            wf("steps")
                .step("a", (i, ctx) -> map("doubled", num(m(i).get("x")) * 2, "marker", ctx.app().marker, "tenant", ctx.context().get("tenant_id")),
                    StepOptions.input(map("x", DSL.input("x"))))
                .step("b", (i, ctx) -> map("plus_one", num(m(i).get("v")) + 1), StepOptions.input(map("v", DSL.output("a", "doubled")))),
            wf("retry").step("flaky", (i, ctx) -> {
                int calls = ctx.app().count("flaky:" + ctx.getTask().workflowId());
                if (calls < 3) throw new IllegalStateException("flaky call " + calls);
                return map("calls", calls);
            }, StepOptions.<App>none().retry(DSL.retryPolicy(3, 100, 2.0, 1000))),
            wf("saga")
                .step("reserve", (i, ctx) -> map("reservation", "res-" + m(i).get("probe")),
                    StepOptions.<App>input(map("probe", DSL.input("probe")))
                        .compensate(DSL.compensation((i, ctx) -> map("released", i), DSL.output("reserve", "reservation"))))
                .step("charge", (i, ctx) -> {
                    throw new NonRetryableException("card declined");
                }),
            wf("parallel")
                .parallel(b -> b.step("p1", (i, ctx) -> map("v", 1)).step("p2", (i, ctx) -> map("v", 2)))
                .step("join", (i, ctx) -> map("sum", num(m(i).get("a")) + num(m(i).get("b"))),
                    StepOptions.input(map("a", DSL.output("p1", "v"), "b", DSL.output("p2", "v")))),
            wf("signal")
                .step("before", (i, ctx) -> map("ok", true))
                .waitFor("approval", "approve", 60_000)
                .step("after", (i, ctx) -> map("approved_by", m(i).get("by")), StepOptions.input(map("by", DSL.output("approval", "by")))),
            wf("timer").timer("pause", 3000).step("after", (i, ctx) -> map("now_ms", System.currentTimeMillis())),
            wf("resume")
                .step("first", (i, ctx) -> map("attempt", ctx.attempt(), "pid", ProcessHandle.current().pid()))
                .step("slow", (i, ctx) -> {
                    if (ctx.attempt() == 1) Thread.sleep(60_000);
                    return map("attempt", ctx.attempt());
                }));

        JoobQClient client = new JoobQClient(System.getenv("JOOBQ_GATEWAY_URL"), System.getenv("JOOBQ_SDK_TOKEN"));
        client.serviceName = "conformance-" + LANG;
        String ttl = System.getenv("CONF_LEASE_TTL_MS");
        JoobQWorker<App> worker = new JoobQWorker<>(client, System.getenv("CONF_WORKER_ID"), List.of(QUEUE, WF_QUEUE), new App())
            .concurrency(8).leaseTtlMs(ttl == null ? 30_000 : Long.parseLong(ttl));
        jobs.forEach(worker::register);
        workflows.forEach(worker::register);
        worker.run();
    }
}
