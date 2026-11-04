// Acme Commerce — Risk, Sanctions & KYC Compliance Microservice (Java SDK)
// Demonstrates the unified JoobQ Job & Workflow DSL (`JobDefinition.of`, `DSL.workflow`,
// `DSL.retryPolicy`, `DSL.compensation`, `DSL.output`, `NonRetryableException`).

import io.joobq.JoobQClient;
import io.joobq.JoobQClient.DSL;
import io.joobq.JoobQClient.JobDefinition;
import io.joobq.JoobQClient.NonRetryableException;
import io.joobq.JoobQClient.WorkflowBlueprint;
import java.util.List;
import java.util.Map;

public final class App {
    public static final class KycComplianceApp {
        public final String serviceName = "risk-compliance-kyc-service";
        public final String watchlistVersion = "OFAC-EU-UN-2026.11";

        public String screenEntity(String merchantId, String jurisdiction) {
            if ("SANCTIONED-ENTITY".equalsIgnoreCase(merchantId)) {
                throw new NonRetryableException("OFAC watchlist hit for merchant=" + merchantId + " in " + jurisdiction);
            }
            return String.format(
                "{\"merchant_id\":\"%s\",\"jurisdiction\":\"%s\",\"watchlist\":\"%s\",\"status\":\"cleared\"}",
                merchantId, jurisdiction, watchlistVersion
            );
        }
    }

    // 1. Declarative Job Definition (mirrors JoobQ::Job)
    public static final JobDefinition<KycComplianceApp> SANCTIONS_SCREENING_JOB = JobDefinition.of(
        "SanctionsScreeningJob",
        "compliance-java",
        3,
        (payloadJson, ctx) -> ctx.getApp().screenEntity("merch_8841", "GB")
    );

    // 2. Declarative Workflow Definition (mirrors JoobQPro::Workflows::DSL)
    public static final WorkflowBlueprint<KycComplianceApp> MERCHANT_KYC_WORKFLOW = DSL.<KycComplianceApp>workflow("MerchantKycVerificationWorkflow")
        .version(1)
        .timeoutMs(900_000L)
        .taskQueue("compliance-java")
        .step(
            "ofac-sanctions-check",
            (inp, ctx) -> ctx.getApp().screenEntity("merch_8841", "GB"),
            DSL.retryPolicy(3, 500, 2.0, 10_000),
            DSL.compensation((prev, ctx) -> "{\"revoked\":true}", DSL.output("ofac-sanctions-check"))
        )
        .step(
            "issue-kyc-certificate",
            (inp, ctx) -> "{\"certificate\":\"KYC-VERIFIED-2026\"}"
        );

    public static void main(String[] args) throws Exception {
        String gatewayUrl = System.getenv().getOrDefault("JOOBQ_GATEWAY_URL", "http://127.0.0.1:8080");
        String token = System.getenv().getOrDefault("JOOBQUI_SDK_TOKEN", "demo-polyglot-sdk-token");
        String workerId = System.getenv().getOrDefault("JOOBQ_WORKER_ID", "java-kyc-compliance-01");
        List<String> queues = List.of(SANCTIONS_SCREENING_JOB.getQueue());

        KycComplianceApp app = new KycComplianceApp();
        JoobQClient client = new JoobQClient(gatewayUrl, token, () -> Map.of(
            "origin_service", app.serviceName,
            "watchlist", app.watchlistVersion
        ));

        client.registerWorker(workerId, queues, 4);
        System.out.printf("[java] Started %s worker=%s queues=%s%n", app.serviceName, workerId, queues);

        JoobQClient.ExecutionContext<KycComplianceApp> ctx = new JoobQClient.ExecutionContext<>(
            app, "lease-demo", workerId, Map.of("tenant_id", "acme-uk"), Map.of(), client
        );
        String kycResult = MERCHANT_KYC_WORKFLOW.execute("{\"merchant_id\":\"merch_8841\"}", ctx);
        System.out.println("[java] Verified KYC workflow: " + kycResult);
    }
}
