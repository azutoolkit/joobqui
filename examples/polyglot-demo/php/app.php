<?php
/**
 * Acme Commerce — VAT Invoicing & PDF Rendering Microservice (PHP SDK)
 * Runs an embedded JoobQWorker inside a simulated PHP invoicing application using `sdks/php/src/JoobQClient.php`.
 */

declare(strict_types=1);

require_once __DIR__ . '/../../../sdks/php/src/JoobQClient.php';

use JoobQ\ExecutionContext;
use JoobQ\JoobQClient;
use JoobQ\JoobQWorker;

final class VatInvoiceApp
{
    public function __construct(
        public readonly string $serviceName = 'invoice-vat-pdf-service',
        public readonly string $taxAuthority = 'EU-VIES-HMRC'
    ) {
    }

    public function renderInvoicePdf(string $orderId, string $tenantId, int $amountCents, string $country): array
    {
        usleep(25000);
        if ($country === 'INVALID-VAT') {
            throw new \RuntimeException("VIES VAT number validation failed for order={$orderId} tenant={$tenantId}");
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

$gatewayUrl = getenv('JOOBQ_GATEWAY_URL') ?: 'http://127.0.0.1:8080';
$sdkToken   = getenv('JOOBQUI_SDK_TOKEN') ?: 'demo-polyglot-sdk-token';
$workerId   = getenv('JOOBQ_WORKER_ID') ?: ('php-vat-invoicing-' . getmypid());
$queues     = ['invoicing-php'];

$app = new VatInvoiceApp();
$client = new JoobQClient($gatewayUrl, $sdkToken, fn () => [
    'origin_service' => $app->serviceName,
    'tax_authority' => $app->taxAuthority,
]);

$worker = new JoobQWorker($client, $workerId, $queues, $app);

$worker->handleJob('GenerateVatInvoicePdfJob', function (array $payload, ExecutionContext $ctx): array {
    $orderId = (string)($payload['order_id'] ?? 'ord_php_101');
    $tenantId = (string)($ctx->context['tenant_id'] ?? 'acme-eu');
    $amountCents = (int)($payload['amount_cents'] ?? 19900);
    $country = (string)($payload['country'] ?? 'DE');

    return $ctx->app->renderInvoicePdf($orderId, $tenantId, $amountCents, $country);
});

$worker->handleWorkflow('MonthlyTaxFilingWorkflow', function (array $input, ExecutionContext $ctx): array {
    $tenantId = (string)($ctx->context['tenant_id'] ?? 'acme-eu');
    $ledgerSummary = $ctx->step('aggregate-vat-ledger', fn () => [
        'tenant_id' => $tenantId,
        'total_vat_cents' => 482900,
        'period' => '2026-11',
    ]);
    $filingReceipt = $ctx->step('submit-vies-declaration', fn () => [
        'declaration_id' => 'VIES-' . random_int(100000, 999999),
        'accepted' => true,
    ]);
    return ['summary' => $ledgerSummary, 'filing' => $filingReceipt];
});

echo "[php] Starting {$app->serviceName} worker={$workerId}\n";
$client->registerWorker($workerId, $queues, 4);
while (true) {
    $tasks = $client->pollTasks($workerId, $queues, 4);
    if (empty($tasks)) {
        usleep(350000);
        continue;
    }
    foreach ($tasks as $task) {
        $worker->processTask($task);
    }
}
