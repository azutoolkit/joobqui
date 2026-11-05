// Benchmark worker for script/sdk-gateway-bench: one no-op job on BENCH_QUEUE, through the Java SDK.
import io.joobq.JoobQClient;
import io.joobq.JoobQClient.JobDefinition;
import io.joobq.JoobQClient.JoobQWorker;
import java.util.List;

public final class Bench {
    public static void main(String[] args) throws Exception {
        String queue = System.getenv("BENCH_QUEUE");
        String concurrency = System.getenv("BENCH_CONCURRENCY");
        JoobQClient client = new JoobQClient(System.getenv("JOOBQ_GATEWAY_URL"), System.getenv("JOOBQUI_SDK_TOKEN"));
        client.serviceName = "sdk-gateway-bench";
        JoobQWorker<Object> worker = new JoobQWorker<>(client, System.getenv("BENCH_WORKER_ID"), List.of(queue), new Object())
            .concurrency(concurrency == null ? 8 : Integer.parseInt(concurrency));
        worker.register(JobDefinition.<Object>of("bench.noop", queue, 0, (p, ctx) -> null));
        worker.run();
    }
}
