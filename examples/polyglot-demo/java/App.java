// Acme Commerce — Risk, Sanctions & KYC Compliance Microservice (Java SDK)
// Demonstrates the unified JoobQ Job & Workflow DSL (`JobDefinition.of`, `DSL.workflow`, `DSL.retryPolicy`,
// `DSL.compensation`, `DSL.output`, `NonRetryableException`) and the worker loop (`JoobQWorker.run`).

import io.joobq.JoobQClient;
import io.joobq.JoobQClient.DSL;
import io.joobq.JoobQClient.JobDefinition;
import io.joobq.JoobQClient.JoobQWorker;
import io.joobq.JoobQClient.NonRetryableException;
import io.joobq.JoobQClient.StepOptions;
import io.joobq.JoobQClient.WorkflowBlueprint;
import java.util.List;
import java.util.Map;

public final class App {
    public static final class KycComplianceApp {
        public final String serviceName = "risk-compliance-kyc-service";
        public final String watchlistVersion = "OFAC-EU-UN-2026.11";

        public Map<String, Object> screenEntity(String merchantId, String jurisdiction) {
            if ("SANCTIONED-ENTITY".equalsIgnoreCase(merchantId)) {
                throw new NonRetryableException("OFAC watchlist hit for merchant=" + merchantId + " in " + jurisdiction);
            }
            return Map.of("merchant_id", merchantId, "jurisdiction", jurisdiction, "watchlist", watchlistVersion, "status", "cleared");
        }
    }

    @SuppressWarnings("unchecked")
    static String field(Object payload, String key, String fallback) {
        Object v = payload instanceof Map<?, ?> m ? ((Map<String, Object>) m).get(key) : null;
        return v == null ? fallback : String.valueOf(v);
    }

    // 1. Declarative Job Definition (mirrors JoobQ::Job)
    public static final JobDefinition<KycComplianceApp> SANCTIONS_SCREENING_JOB = JobDefinition.<KycComplianceApp>of(
        "SanctionsScreeningJob", "compliance-java", 3,
        (payload, ctx) -> ctx.app().screenEntity(
            "true".equals(field(payload, "simulate_error", "false")) ? "SANCTIONED-ENTITY" : field(payload, "merchant_id", "merch_8841"),
            field(payload, "jurisdiction", "GB"))
    ).encryptedFields("tax_id");

    // 2. Declarative Workflow Definition (mirrors JoobQPro::Workflows::DSL)
    public static final WorkflowBlueprint<KycComplianceApp> MERCHANT_KYC_WORKFLOW = DSL.<KycComplianceApp>workflow("MerchantKycVerificationWorkflow")
        .taskQueue("compliance-java")
        .step("ofac-sanctions-check",
            (inp, ctx) -> ctx.app().screenEntity(field(inp, "merchant_id", "merch_8841"), "GB"),
            StepOptions.<KycComplianceApp>input(DSL.input())
                .retry(DSL.retryPolicy(3, 500, 2.0, 10_000))
                .compensate(DSL.compensation((prev, ctx) -> Map.of("revoked", true), DSL.output("ofac-sanctions-check"))))
        .step("issue-kyc-certificate", (inp, ctx) -> Map.of("certificate", "KYC-VERIFIED-2026"));

    public static void main(String[] args) throws Exception {
        String gatewayUrl = System.getenv().getOrDefault("JOOBQ_GATEWAY_URL", "http://127.0.0.1:8080");
        String token = System.getenv().getOrDefault("JOOBQUI_SDK_TOKEN", "demo-polyglot-sdk-token");
        String workerId = System.getenv().getOrDefault("JOOBQ_WORKER_ID", "java-kyc-compliance-01");

        KycComplianceApp app = new KycComplianceApp();
        JoobQClient client = new JoobQClient(gatewayUrl, token, () -> Map.of("origin_service", app.serviceName, "watchlist", app.watchlistVersion));
        client.serviceName = app.serviceName;
        System.out.printf("[java] Started %s worker=%s%n", app.serviceName, workerId);
        new JoobQWorker<>(client, workerId, List.of("compliance-java"), app)
            .register(SANCTIONS_SCREENING_JOB)
            .register(MERCHANT_KYC_WORKFLOW)
            .run();
    }
}
