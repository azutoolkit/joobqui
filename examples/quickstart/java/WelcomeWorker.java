import io.joobq.JoobQClient;
import io.joobq.JoobQClient.JobDefinition;
import io.joobq.JoobQClient.JoobQWorker;
import java.util.List;
import java.util.Map;

public class WelcomeWorker {
    public static void main(String[] args) throws Exception {
        JobDefinition welcomeEmail = JobDefinition.of("welcome.email", "default", 3, (payload, ctx) -> {
            Object to = ((Map<?, ?>) payload).get("to");
            System.out.println("Welcome email sent to " + to);
            return Map.of("sent_to", to);
        });

        JoobQClient client = new JoobQClient(System.getenv("JOOBQ_GATEWAY_URL"), System.getenv("JOOBQ_SDK_TOKEN"));
        JoobQWorker worker = new JoobQWorker(client, "welcome-worker-1", List.of("default"));
        worker.register(welcomeEmail);
        worker.run();
    }
}
