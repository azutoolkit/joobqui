<?php
/**
 * Acme Commerce — VAT Invoicing & PDF Rendering Microservice (PHP SDK)
 * Demonstrates the unified JoobQ Job & Workflow DSL (`Job`, `DSL::workflow`, `DSL::input`,
 * `DSL::output`, `DSL::retryPolicy`, `DSL::compensation`, `NonRetryableException`,
 * `$worker->registerJob()`, `$worker->registerWorkflow()`).
 */

declare(strict_types=1);

require_once __DIR__ . '/../../../sdks/php/src/JoobQClient.php';

use JoobQ\DSL;
use JoobQ\ExecutionContext;
use JoobQ\Job;
use JoobQ\JoobQClient;
use JoobQ\JoobQWorker;
use JoobQ\NonRetryableException;

final class VatInvoiceApp
{
    public function __construct(
        public readonly string $serviceName = 'invoice-vat-pdf-service',
        public readonly string $taxAuthority = 'EU-VIES-HMRC'
    ) {
    }

    /** The application, built once when the process boots. The worker runs inside it, so handlers use it directly. */
    public static function instance(): self
    {
        static $app = null;
        return $app ??= new self();
    }

    public function renderInvoicePdf(string $orderId, string $tenantId, int $amountCents, string $country): array
    {
        usleep(25000);
        if ($country === 'INVALID-VAT') {
            throw new NonRetryableException("VIES VAT number validation failed for order={$orderId} tenant={$tenantId}");
        }
        $vatRate = in_array($country, ['DE', 'FR', 'GB', 'ES'], true) ? 0.20 : 0.0;
        return [
            'invoice_number' => 'INV-' . strtoupper($tenantId) . '-' . random_int(10000, 99999),
            'order_id' => $orderId,
            'net_cents' => $amountCents,
            'vat_cents' => (int)round($amountCents * $vatRate),
            'pdf_url' => "s3://acme-invoices/{$tenantId}/{$orderId}.pdf",
        ];
    }
}

// 1. Declarative Job Definition (mirrors `JoobQ::Job`)
final class GenerateVatInvoicePdfJob extends Job
{
    public static string $queue = 'invoicing-php';
    public static int $retries = 3;
    public static array $encryptedFields = ['vat_registration_no'];

    public static function perform(array $payload, ExecutionContext $ctx): array
    {
        $orderId = (string)($payload['order_id'] ?? 'ord_php_101');
        $tenantId = (string)($ctx->context['tenant_id'] ?? 'acme-eu');
        $amountCents = (int)($payload['amount_cents'] ?? 19900);
        $country = (string)($payload['country'] ?? 'DE');
        if (!empty($payload['simulate_error'])) {
            throw new NonRetryableException("VAT number rejected by the tax authority for order {$orderId}");
        }

        return VatInvoiceApp::instance()->renderInvoicePdf($orderId, $tenantId, $amountCents, $country);
    }
}

// 2. Declarative Workflow Definition (mirrors `JoobQPro::Workflows::DSL`)
$monthlyTaxFilingWorkflow = DSL::workflow('MonthlyTaxFilingWorkflow', version: 1, timeoutMs: 900000, taskQueue: 'invoicing-php')
    ->step(
        'aggregate-vat-ledger',
        fn (mixed $inp, ExecutionContext $ctx) => [
            'tenant_id' => (string)($ctx->context['tenant_id'] ?? 'acme-eu'),
            'total_vat_cents' => 482900,
            'period' => '2026-11',
        ],
        input: ['period' => DSL::input('period')],
        retry: DSL::retryPolicy(attempts: 3, initialMs: 500)
    )
    ->step(
        'submit-vies-declaration',
        fn (mixed $inp, ExecutionContext $ctx) => [
            'declaration_id' => 'VIES-' . random_int(100000, 999999),
            'total_vat_cents' => is_array($inp) ? ($inp['total_vat_cents'] ?? 482900) : 482900,
            'accepted' => true,
        ],
        input: ['total_vat_cents' => DSL::output('aggregate-vat-ledger', 'total_vat_cents')]
    );

$gatewayUrl = getenv('JOOBQ_GATEWAY_URL') ?: 'http://127.0.0.1:8080';
$sdkToken   = getenv('JOOBQUI_SDK_TOKEN') ?: 'demo-polyglot-sdk-token';
$workerId   = getenv('JOOBQ_WORKER_ID') ?: ('php-vat-invoicing-' . getmypid());
$queues     = ['invoicing-php'];

$app = VatInvoiceApp::instance();
$client = new JoobQClient($gatewayUrl, $sdkToken, fn () => [
    'origin_service' => $app->serviceName,
    'tax_authority' => $app->taxAuthority,
]);

$worker = new JoobQWorker($client, $workerId, $queues, serviceName: $app->serviceName);
$worker->registerJob(GenerateVatInvoicePdfJob::class)->registerWorkflow($monthlyTaxFilingWorkflow);

echo "[php] Starting {$app->serviceName} worker={$workerId}\n";
$worker->run(); // polls, runs one task at a time, renews its lease; SIGTERM drains and deregisters
