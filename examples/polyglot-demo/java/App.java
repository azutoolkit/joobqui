// Acme Commerce — Risk, Sanctions & KYC Compliance Microservice (Java SDK)
// Runs an embedded worker loop inside a simulated Java compliance application using `io.joobq.JoobQClient`.

import io.joobq.JoobQClient;
import java.util.List;
import java.util.Map;

public final class App {
    public static final class KycComplianceApp {
        public final String serviceName = "risk-compliance-kyc-service";
        public final String watchlistVersion = "OFAC-EU-UN-2026.11";

        public String screenEntity(String merchantId, String jurisdiction) {
            if ("SANCTIONED-ENTITY".equalsIgnoreCase(merchantId)) {
                throw new IllegalStateException("OFAC watchlist hit for merchant=" + merchantId + " in " + jurisdiction);
            }
            return String.format(
                "{\"merchant_id\":\"%s\",\"jurisdiction\":\"%s\",\"watchlist\":\"%s\",\"status\":\"cleared\"}",
                merchantId, jurisdiction, watchlistVersion
            );
        }
    }

    public static void main(String[] args) throws Exception {
        String gatewayUrl = System.getenv().getOrDefault("JOOBQ_GATEWAY_URL", "http://127.0.0.1:8080");
        String token = System.getenv().getOrDefault("JOOBQUI_SDK_TOKEN", "demo-polyglot-sdk-token");
        String workerId = System.getenv().getOrDefault("JOOBQ_WORKER_ID", "java-kyc-compliance-01");
        List<String> queues = List.of("compliance-java");

        KycComplianceApp app = new KycComplianceApp();
        JoobQClient client = new JoobQClient(gatewayUrl, token, () -> Map.of(
            "origin_service", app.serviceName,
            "watchlist", app.watchlistVersion
        ));

        client.registerWorker(workerId, queues, 4);
        System.out.printf("[java] Started %s worker=%s queues=%s%n", app.serviceName, workerId, queues);

        // Example ExecutionContext checkpoint usage inside a compliance workflow step:
        JoobQClient.ExecutionContext<KycComplianceApp> ctx = new JoobQClient.ExecutionContext<>(
            app, "lease-demo", workerId, Map.of("tenant_id", "acme-uk"), Map.of(), client
        );
        String kycResult = ctx.step("ofac-sanctions-check", () -> ctx.getApp().screenEntity("merch_8841", "GB"));
        System.out.println("[java] Verified KYC step: " + kycResult);
    }
}
