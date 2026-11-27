<script setup lang="ts">
import { Copy, Cpu, ExternalLink, Layers, Terminal, Users, X } from 'lucide-vue-next'
import { toast } from 'vue-sonner'

useHead({ title: 'Workers · JoobQ Console' })
const store = useWorkerStore()
const ns = useNamespaceFilter()
const { supports } = useCapabilities()
const now = useClock()
onMounted(() => store.load())

const filteredWorkers = computed(() => store.list.filter((w) => ns.matchesWorker(w)))
const healthyFiltered = computed(() => filteredWorkers.value.filter((w) => !store.isStale(w)))

type SdkLang = 'crystal' | 'python' | 'typescript' | 'ruby' | 'go' | 'rust' | 'java' | 'php' | 'dotnet' | 'elixir'
const SDK_LANGS: readonly SdkLang[] = ['crystal', 'python', 'typescript', 'ruby', 'go', 'rust', 'java', 'php', 'dotnet', 'elixir']
const selectedSdk = ref<SdkLang>('python')
const sdkSnippets: Record<SdkLang, string> = {
  crystal: `struct FraudRiskAssessmentJob
  include JoobQ::Job
  @queue = "billing-python"
  @retries = 3
  encrypted_property card_last4 : String = "", job_name: "FraudRiskAssessmentJob"
  def perform; end
end

OrderFulfilment = workflow "OrderCheckoutWorkflow", version: 1, timeout: 15.minutes do
  step :reserve_inventory, ReserveInventory,
    input: {order_id: input(:order_id), sku: input(:sku)},
    retry: retry_policy(attempts: 3, initial: 500.milliseconds),
    compensate: compensation(ReleaseInventory, input: output(:reserve_inventory))
  step :capture_payment, CapturePayment, input: {order_id: input(:order_id), reservation: output(:reserve_inventory, :reservation_id)}
end`,
  python: `from joobq import Job, JoobQClient, JoobQWorker, workflow, retry_policy, compensation, input, output
from billing.services import fraud_engine, inventory, payments  # your application's own services, built at boot

class FraudRiskAssessmentJob(Job):
    queue = "billing-python"
    retries = 3
    encrypted_fields = ["card_last4"]
    @staticmethod
    def perform(payload, ctx):
        return fraud_engine.score_transaction(payload)

OrderCheckoutWorkflow = (
    workflow("OrderCheckoutWorkflow", version=1, timeout_ms=900_000)
    .step("reserve_inventory", lambda inp, ctx: inventory.reserve(inp["sku"]),
          input={"order_id": input("order_id"), "sku": input("sku")},
          retry=retry_policy(attempts=3, initial_ms=500),
          compensate=compensation(lambda inp, ctx: inventory.release(inp["id"]), input=output("reserve_inventory")))
    .step("capture_payment", lambda inp, ctx: payments.charge(inp),
          input={"order_id": input("order_id"), "reservation_id": output("reserve_inventory", "id")})
)

worker = JoobQWorker(client, "py-worker-1", service_name="ai-fraud-billing-service", team="payments-fintech")
worker.register_job(FraudRiskAssessmentJob).register_workflow(OrderCheckoutWorkflow).start()`,
  typescript: `import { defineJob, workflow, retryPolicy, compensation, input, output, JoobQWorker } from './sdks/typescript'
import { inventory, payments } from './services' // your application's own services, built at boot

const CapturePaymentJob = defineJob({
  name: 'CapturePaymentJob',
  queue: 'orders-typescript',
  retries: 3,
  encryptedFields: ['card_token'],
  async perform(payload, ctx) { return await payments.capturePayment(payload.order_id, payload.amount_cents) },
})

const OrderCheckoutWorkflow = workflow('OrderCheckoutWorkflow', { version: 1, timeoutMs: 900_000 })
  .step('reserve-inventory', async (inp, ctx) => inventory.reserveStock(inp.sku), {
    input: { order_id: input('order_id'), sku: input('sku') },
    retry: retryPolicy({ attempts: 3, initialMs: 500 }),
    compensate: compensation(async (inp, ctx) => inventory.releaseStock(inp.reservationId), { input: output('reserve-inventory') }),
  })
  .step('capture-stripe-payment', async (inp, ctx) => payments.capturePayment(inp.order_id, inp.amount_cents), {
    input: { order_id: input('order_id'), reservation_id: output('reserve-inventory', 'reservationId') },
  })

worker.registerJob(CapturePaymentJob).registerWorkflow(OrderCheckoutWorkflow)`,
  ruby: `class TransactionalEmailJob
  include JoobQ::Job
  queue "crm-ruby"
  retries 3
  encrypted_fields "recipient"
  def self.perform(payload, ctx)
    Mailer.deliver_email(payload)
  end
end

CustomerOnboardingWorkflow = JoobQ.workflow("CustomerOnboardingWorkflow", version: 1, timeout_ms: 900_000) do
  step :provision_crm_workspace, ->(inp, ctx) { Crm.provision(inp) },
       input: { tenant_id: input(:tenant_id), plan: input(:plan) },
       retry: retry_policy(attempts: 3, initial_ms: 500),
       compensate: compensation(->(inp, ctx) { Crm.deprovision(inp["crm_account_id"]) }, input: output(:provision_crm_workspace))
  step :send_welcome_email, ->(inp, ctx) { Mailer.deliver_welcome(inp) },
       input: { tenant_id: input(:tenant_id), crm_account_id: output(:provision_crm_workspace, :crm_account_id) }
end

worker.register_job(TransactionalEmailJob).register_workflow(CustomerOnboardingWorkflow)`,
  go: `var AllocateWarehouseShipmentJob = joobq.DefineJob("AllocateWarehouseShipmentJob", joobq.JobOptions{
    Queue: "fulfillment-go", Retries: 3,
}, func(payload map[string]any, ec *joobq.ExecutionContext) (any, error) {
    return logistics.AllocateShipment(fmt.Sprint(payload["order_id"]))
})

var InternationalCustomsWorkflow = joobq.Workflow("InternationalCustomsWorkflow").
    Step("validate-hs-tariff-codes", validateTariff,
        joobq.WithInput(map[string]any{"order_id": joobq.Input("order_id")}),
        joobq.WithRetry(joobq.RetryPolicy(3, 500, 2.0, 10000))).
    Step("book-air-waybill", bookWaybill,
        joobq.WithInput(map[string]any{"hs_code": joobq.Output("validate-hs-tariff-codes", "hs_code")}))

worker.RegisterJob(AllocateWarehouseShipmentJob).RegisterWorkflow(InternationalCustomsWorkflow)`,
  rust: `let job = JobDef::new("SettleLedgerBatchJob", "ledger-rust", |payload, ctx| {
    LEDGER.post_journal_entry("settlement", 125_000)
}).retries(3).encrypted_fields(vec!["iban".into()]);

let wf = Workflow::new("TreasuryReconciliationWorkflow")
    .step("lock-escrow-account", |inp, ctx| LEDGER.post_journal_entry("escrow", 125_000),
          Some(retry_policy(3, 500, 2.0, 10_000)),
          Some(Compensation::new(|prev, ctx| LEDGER.reverse_journal_entry("escrow"), Some(output("lock-escrow-account", None)))))
    .step("credit-merchant-payout", |inp, ctx| LEDGER.post_journal_entry("payout", 125_000), None, None);`,
  java: `var job = JobDefinition.of("SanctionsScreeningJob", "compliance-java", 3,
    (payload, ctx) -> KYC.screenEntity("merch_8841", "GB"));

var wf = DSL.workflow("MerchantKycVerificationWorkflow")
    .step("ofac-sanctions-check", (inp, ctx) -> KYC.screenEntity("merch_8841", "GB"),
          DSL.retryPolicy(3, 500, 2.0, 10_000),
          DSL.compensation((prev, ctx) -> "{\\"revoked\\":true}", DSL.output("ofac-sanctions-check")))
    .step("issue-kyc-certificate", (inp, ctx) -> "{\\"certificate\\":\\"KYC-VERIFIED-2026\\"}");`,
  php: `final class GenerateVatInvoicePdfJob extends Job {
    public static string $queue = 'invoicing-php';
    public static int $retries = 3;
    public static array $encryptedFields = ['vat_registration_no'];
    public static function perform(array $payload, ExecutionContext $ctx): array {
        return InvoiceRenderer::instance()->renderInvoicePdf($payload['order_id']);
    }
}

$wf = DSL::workflow('MonthlyTaxFilingWorkflow')
    ->step('aggregate-vat-ledger', fn ($in, $ctx) => ['total_vat_cents' => 482900],
           input: ['period' => DSL::input('period')], retry: DSL::retryPolicy(attempts: 3, initialMs: 500))
    ->step('submit-vies-declaration', fn ($in, $ctx) => ['accepted' => true],
           input: ['total_vat_cents' => DSL::output('aggregate-vat-ledger', 'total_vat_cents')]);

$worker->registerJob(GenerateVatInvoicePdfJob::class)->registerWorkflow($wf);`,
  dotnet: `var job = JobDefinition.Define("SyncInventoryLedgerJob", "erp-dotnet", 3,
    (payload, ctx) => Erp.SyncSkuInventoryAsync("SKU-PRO-CONSOLE", -1, "acme-us"));

var wf = Dsl.Workflow("PurchaseOrderReplenishmentWorkflow")
    .Step("reconcile-sap-stock", (inp, ctx) => Erp.SyncSkuInventoryAsync("SKU-PRO-CONSOLE", -2, "acme-us"),
          retry: Dsl.RetryPolicy(attempts: 3, initialMs: 500),
          compensate: Dsl.Compensation((prev, ctx) => Erp.SyncSkuInventoryAsync("SKU-PRO-CONSOLE", +2, "acme-us"), Dsl.Output("reconcile-sap-stock")))
    .Step("issue-supplier-po", (inp, ctx) => Task.FromResult<object?>(new { po_number = "PO-2026-991" }));`,
  elixir: `defmodule Billing.ReconcileLedgerJob do
  use JoobQ.Worker, queue: "ledger-elixir", job_type: "ledger.reconcile", max_retries: 3

  @impl JoobQ.Worker
  def perform(%JoobQ.Job{payload: payload}), do: Ledger.reconcile(payload["account_id"])
end

import JoobQ.Workflow

settlement =
  new("LedgerSettlementWorkflow", task_queue: "ledger-elixir")
  |> step("lock-escrow", &Ledger.lock_escrow/2,
    input: %{account_id: input("account_id")},
    retry: retry(attempts: 3),
    compensate: compensation(&Ledger.release_escrow/2))
  |> step("credit-payout", &Ledger.credit_payout/2, input: %{escrow: output("lock-escrow", "escrow_id")})

children = [{JoobQ, url: url, token: token, queues: ["ledger-elixir"], workers: [Billing.ReconcileLedgerJob], workflows: [settlement]}]`,
}
async function copySnippet() {
  try {
    await navigator.clipboard.writeText(sdkSnippets[selectedSdk.value])
    toast.success('Copied worker snippet')
  } catch {
    toast.error('Could not copy snippet')
  }
}
</script>

<template>
  <PageHeader title="Workers" :description="`${healthyFiltered.length} of ${filteredWorkers.length} nodes reporting${ns.isFiltered.value ? ` (filtered from ${store.list.length})` : ''}`">
    <Button as="a" variant="outline" size="sm" href="/api/v1/sdk/openapi.json" target="_blank" rel="noopener noreferrer">
      <ExternalLink class="size-3.5" /> SDK OpenAPI 3.1
    </Button>
  </PageHeader>
  <UnsupportedState v-if="!supports('worker_registry')" feature="the worker registry (joobq 0.4.2+)" />
  <template v-else>
    <div v-if="ns.teams.value.length > 0 || ns.workers.value.length > 0 || ns.services.value.length > 0" class="mb-4 flex flex-wrap items-center gap-2 rounded-lg border bg-muted/20 p-3">
      <div class="flex flex-wrap items-center gap-1.5">
        <span class="mr-1 inline-flex items-center gap-1 text-xs font-medium text-muted-foreground"><Users class="size-3.5" /> Teams:</span>
        <Button
          size="sm"
          :variant="!ns.selectedTeam.value ? 'selected' : 'outline'"
          class="h-7 px-2.5 text-xs"
          @click="ns.setTeam('')"
        >
          All ({{ store.list.length }})
        </Button>
        <Button
          v-for="t in ns.teams.value"
          :key="t.name"
          size="sm"
          :variant="ns.selectedTeam.value === t.name ? 'selected' : 'outline'"
          class="h-7 px-2.5 font-mono text-xs"
          @click="ns.setTeam(ns.selectedTeam.value === t.name ? '' : t.name)"
        >
          {{ t.name }} <span class="ml-1 opacity-70">({{ t.workerCount }})</span>
        </Button>
      </div>
      <div class="h-4 w-px bg-border" />
      <div class="flex flex-wrap items-center gap-1.5">
        <span class="mr-1 inline-flex items-center gap-1 text-xs font-medium text-muted-foreground"><Cpu class="size-3.5" /> Workers:</span>
        <Button
          size="sm"
          :variant="!ns.selectedWorker.value ? 'selected' : 'outline'"
          class="h-7 px-2.5 text-xs"
          @click="ns.setWorker('')"
        >
          All workers
        </Button>
        <Button
          v-for="w in ns.workers.value"
          :key="w.id"
          size="sm"
          :variant="ns.selectedWorker.value === w.id ? 'selected' : 'outline'"
          class="h-7 px-2.5 font-mono text-xs"
          @click="ns.setWorker(ns.selectedWorker.value === w.id ? '' : w.id)"
        >
          {{ w.host }} <span class="ml-1 opacity-70">({{ w.language }})</span>
        </Button>
      </div>
      <div class="h-4 w-px bg-border" />
      <div class="flex flex-wrap items-center gap-1.5">
        <span class="mr-1 inline-flex items-center gap-1 text-xs font-medium text-muted-foreground"><Layers class="size-3.5" /> Services:</span>
        <Button
          size="sm"
          :variant="!ns.selectedService.value ? 'selected' : 'outline'"
          class="h-7 px-2.5 text-xs"
          @click="ns.setService('')"
        >
          All services
        </Button>
        <Button
          v-for="s in ns.services.value"
          :key="s.name"
          size="sm"
          :variant="ns.selectedService.value === s.name ? 'selected' : 'outline'"
          class="h-7 px-2.5 font-mono text-xs"
          @click="ns.setService(ns.selectedService.value === s.name ? '' : s.name)"
        >
          {{ s.name }}
        </Button>
      </div>
      <Button v-if="ns.isFiltered.value" size="sm" variant="ghost" class="ml-auto h-7 px-2 text-xs" @click="ns.clearFilter()">
        <X class="size-3.5" /> Clear filters
      </Button>
    </div>

    <p v-if="store.error" class="rounded-lg border border-danger/40 bg-danger/10 px-4 py-3 text-sm text-danger" role="alert">{{ store.error }}</p>
    <div v-if="!store.loaded" class="grid gap-4 md:grid-cols-2 xl:grid-cols-3"><Skeleton v-for="i in 3" :key="i" class="h-60" /></div>
    <EmptyState v-else-if="filteredWorkers.length === 0" :icon="Cpu" :title="ns.isFiltered.value ? 'No workers match the active team/service filter' : 'No workers connected'" :description="ns.isFiltered.value ? 'Clear the team or service namespace filter to see all registered workers.' : 'Start a Crystal worker or connect a Polyglot SDK worker over /api/v1/sdk; it registers itself and shows up here within seconds.'" />
    <div v-else class="grid gap-4 md:grid-cols-2 xl:grid-cols-3">
      <WorkerCard v-for="w in filteredWorkers" :key="w.id" :worker="w" :stale="store.isStale(w)" :now="now" />
    </div>

    <Card class="mt-4">
      <CardHeader class="flex-row flex-wrap items-center justify-between gap-2 space-y-0">
        <div>
          <CardTitle class="flex items-center gap-2 text-sm"><Terminal class="size-4" /> Polyglot SDK Gateway · <code class="font-mono text-xs">/api/v1/sdk</code></CardTitle>
          <CardDescription class="mt-1 text-xs">Connect workers in Go, Python, TypeScript, Ruby, Java, Rust, PHP, .NET, or Crystal using <code class="font-mono">Bearer JOOBQUI_SDK_TOKEN</code>.</CardDescription>
        </div>
        <div class="flex flex-wrap items-center gap-1.5">
          <Button v-for="lang in SDK_LANGS" :key="lang" size="sm" :variant="selectedSdk === lang ? 'selected' : 'outline'" class="h-7 px-2.5 font-mono text-xs uppercase" @click="selectedSdk = lang">{{ lang }}</Button>
          <Button size="sm" variant="ghost" class="h-7 px-2.5 text-xs" @click="copySnippet"><Copy class="size-3.5" /> Copy</Button>
        </div>
      </CardHeader>
      <CardContent>
        <CodeHighlighter :code="sdkSnippets[selectedSdk]" :language="selectedSdk" />
      </CardContent>
    </Card>
  </template>
</template>
