// Acme Commerce — ERP & Warehouse Inventory Sync Microservice (.NET SDK)
// Demonstrates the unified JoobQ Job & Workflow DSL (`JobDefinition<T>.Define`, `Dsl.Workflow`,
// `Dsl.RetryPolicy`, `Dsl.Compensation`, `Dsl.Output`, `NonRetryableException`) and the worker loop (`JoobQWorker.RunAsync`).

using System;
using System.Collections.Generic;
using System.Threading.Tasks;
using JoobQ;

namespace Acme.ErpSync
{
    public sealed class ErpSyncApp
    {
        public string ServiceName { get; } = "erp-inventory-sync-service";
        public string ErpSystem { get; } = "NetSuite-SAP-Bridge-v3";

        public Task<object?> SyncSkuInventoryAsync(string sku, int deltaQty, string tenantId)
        {
            if (sku == "SKU-DEADLOCK-ERR")
            {
                throw new NonRetryableException($"SAP RFC lock conflict on material={sku} for tenant={tenantId}");
            }
            return Task.FromResult<object?>(new
            {
                sku,
                delta_qty = deltaQty,
                tenant_id = tenantId,
                erp_system = ErpSystem,
                synced_at = DateTimeOffset.UtcNow.ToString("O")
            });
        }
    }

    public static class Program
    {
        // 1. Declarative Job Definition (mirrors JoobQ::Job)
        public static readonly JobDefinition<ErpSyncApp> SyncInventoryLedgerJob = JobDefinition<ErpSyncApp>.Define(
            name: "SyncNetSuiteInventoryJob",
            queue: "erp-dotnet",
            retries: 3,
            perform: (payload, ctx) => payload?["simulate_error"]?.GetValue<bool>() == true
                ? throw new NonRetryableException($"SAP RFC lock conflict on material={payload?["sku"]}")
                : ctx.App.SyncSkuInventoryAsync(payload?["sku"]?.GetValue<string>() ?? "SKU-PRO-CONSOLE", -1,
                ctx.Context.GetValueOrDefault("tenant_id")?.GetValue<string>() ?? "acme-us")
        );

        // 2. Declarative Workflow Definition (mirrors JoobQPro::Workflows::DSL)
        public static readonly WorkflowBlueprint<ErpSyncApp> PurchaseOrderReplenishmentWorkflow =
            Dsl.Workflow<ErpSyncApp>("PurchaseOrderReplenishmentWorkflow", version: 1, timeoutMs: 900000, taskQueue: "erp-dotnet")
                .Step(
                    "reconcile-sap-stock",
                    (inp, ctx) => ctx.App.SyncSkuInventoryAsync("SKU-PRO-CONSOLE", -2, "acme-us"),
                    retry: Dsl.RetryPolicy(attempts: 3, initialMs: 500),
                    compensate: Dsl.Compensation<ErpSyncApp>(
                        (prev, ctx) => ctx.App.SyncSkuInventoryAsync("SKU-PRO-CONSOLE", +2, "acme-us"),
                        Dsl.Output("reconcile-sap-stock")
                    )
                )
                .Step(
                    "issue-supplier-po",
                    (inp, ctx) => Task.FromResult<object?>(new { po_number = "PO-2026-991", status = "issued" })
                );

        public static async Task Main(string[] args)
        {
            var gatewayUrl = Environment.GetEnvironmentVariable("JOOBQ_GATEWAY_URL") ?? "http://127.0.0.1:8080";
            var sdkToken = Environment.GetEnvironmentVariable("JOOBQUI_SDK_TOKEN") ?? "demo-polyglot-sdk-token";
            var workerId = Environment.GetEnvironmentVariable("JOOBQ_WORKER_ID") ?? $"dotnet-erp-sync-{Environment.ProcessId}";
            var queues = new[] { SyncInventoryLedgerJob.Queue };

            var app = new ErpSyncApp();
            var client = new JoobQClient(
                gatewayUrl,
                sdkToken,
                contextProvider: () => new Dictionary<string, object?>
                {
                    ["origin_service"] = app.ServiceName,
                    ["erp_bridge"] = app.ErpSystem
                });

            client.ServiceName = app.ServiceName;
            Console.WriteLine($"[dotnet] Started {app.ServiceName} worker={workerId} queues={string.Join(",", queues)}");
            await new JoobQWorker<ErpSyncApp>(client, workerId, queues, app)
                .Register(SyncInventoryLedgerJob)
                .Register(PurchaseOrderReplenishmentWorkflow)
                .RunAsync();
        }
    }
}
