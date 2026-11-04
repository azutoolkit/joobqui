// Acme Commerce — ERP & Warehouse Inventory Sync Microservice (.NET SDK)
// Demonstrates `JoobQ.JoobQClient` and `JoobQ.ExecutionContext<ErpSyncApp>` inside a .NET worker service.

using System;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;
using JoobQ;

namespace Acme.ErpSync
{
    public sealed class ErpSyncApp
    {
        public string ServiceName { get; } = "erp-inventory-sync-service";
        public string ErpSystem { get; } = "NetSuite-SAP-Bridge-v3";

        public Task<object> SyncSkuInventoryAsync(string sku, int deltaQty, string tenantId)
        {
            if (sku == "SKU-DEADLOCK-ERR")
            {
                throw new InvalidOperationException($"SAP RFC lock conflict on material={sku} for tenant={tenantId}");
            }
            return Task.FromResult<object>(new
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
        public static async Task Main(string[] args)
        {
            var gatewayUrl = Environment.GetEnvironmentVariable("JOOBQ_GATEWAY_URL") ?? "http://127.0.0.1:8080";
            var sdkToken = Environment.GetEnvironmentVariable("JOOBQUI_SDK_TOKEN") ?? "demo-polyglot-sdk-token";
            var workerId = Environment.GetEnvironmentVariable("JOOBQ_WORKER_ID") ?? $"dotnet-erp-sync-{Environment.ProcessId}";
            var queues = new[] { "erp-dotnet" };

            var app = new ErpSyncApp();
            var client = new JoobQClient(
                gatewayUrl,
                sdkToken,
                contextProvider: () => new Dictionary<string, object?>
                {
                    ["origin_service"] = app.ServiceName,
                    ["erp_bridge"] = app.ErpSystem
                });

            await client.RegisterWorkerAsync(workerId, queues, concurrency: 4);
            Console.WriteLine($"[dotnet] Started {app.ServiceName} worker={workerId} queues={string.Join(",", queues)}");

            // Example ExecutionContext checkpoint usage inside a replenishment workflow:
            var ctx = new ExecutionContext<ErpSyncApp>(
                app,
                leaseToken: "demo-lease",
                workerId: workerId,
                context: new Dictionary<string, object?> { ["tenant_id"] = "acme-us" },
                checkpoints: null,
                client: client);

            var synced = await ctx.StepAsync("reconcile-sap-stock", () => ctx.App.SyncSkuInventoryAsync("SKU-PRO-CONSOLE", -2, "acme-us"));
            Console.WriteLine($"[dotnet] Reconciled stock step: {synced}");
        }
    }
}
