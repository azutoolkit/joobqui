# Acme Commerce — Real-World Polyglot Worker & Application Demo

This directory contains realistic microservice applications and embedded JoobQ workers for all **10 supported languages** (`Python`, `TypeScript`, `Ruby`, `Go`, `Rust`, `Java`, `PHP`, `.NET`, `Elixir`, and `Crystal`).

Each application demonstrates how a real service embeds a `JoobQWorker` using the **Unified Cross-Language Job & Workflow DSL** (mirroring `JoobQ::Job` and `JoobQPro::Workflows::DSL` in Crystal):
1. **Unified Declarative Job DSL**: Define jobs with queue, retries, expiration, encrypted fields, and unique deduplication TTL across every SDK (`class MyJob(Job)` in Python, `defineJob({...})` in TypeScript, `include JoobQ::Job` in Ruby, `joobq.DefineJob(...)` in Go, `JobDefinition::new(...)` in Rust, `Job.define(...)` in Java/PHP/.NET, `use JoobQ.Worker` in Elixir), and raise `NonRetryableError` / `NonRetryableException` to bypass retries on permanent failures.
2. **Unified Workflow & Saga DSL**: Build multi-step workflows with `workflow(name)`, `.step(name, activity, input=..., retry=..., compensate=...)`, `.parallel(...)`, `.sequence(...)`, `.wait_for(...)`, `.timer(...)`, `.query(...)`, and declarative data references (`input("order_id")`, `output("reserve", "reservation_id")`, `ref(...)`) with automatic reverse-order Saga compensation unwinding when a downstream step fails.
3. **Your application's own dependencies**: each worker runs inside its booted application, headless, the way Sidekiq runs a Rails app. Handlers use the application's database pools, payment gateways, ML fraud models or ERP clients directly (a singleton built at boot in every demo); what differs per tenant is looked up from `ctx.context["tenant_id"]`.
4. **Ambient Request & Tenant Context Propagation (`ctx.context`) & Team/Service Filtering**: `team`, `service_name`, `tenant_id`, `region`, `request_id`, and W3C `traceparent` automatically forwarded across service boundaries (`Python -> TypeScript -> Go -> Ruby`) and filterable in the JoobQUI console header.
5. **Cross-Language Stacktrace & DLQ Observability**: Periodic simulated failures emit language-native `stack_frames` and `raw_stacktrace` payloads visible in `/ui/dlq` and `/ui/workflows`.

---

## Quick Start

The demo runs on the local stack of `script/dev-console` (a self-hosted console with its own Redis, PostgreSQL and workers). From the
repository root, start the stack and wait for its "ready" line:

```bash
./script/dev-console
```

Then, in another terminal, start the demo's workers and traffic:

```bash
./script/polyglot-demo
```

Or run it in the background and inspect live status:

```bash
./script/polyglot-demo --daemon
./script/polyglot-demo --status
./script/polyglot-demo --stop
```

Then open **https://localhost:4444/ui/** and sign in with `developer@example.test` and the password both scripts print
(`secrets/local-development/password`). The server's certificate comes from the stack's own authority,
`secrets/local-development/ca.pem`.

The workers do not have to trust that authority: `script/polyglot-demo` starts a loopback relay
(`script/fixtures/tls_relay.py`, `http://127.0.0.1:8080`, `POLYGLOT_RELAY_PORT` to change it) and gives it to them as
`JOOBQ_GATEWAY_URL`. The Crystal workers are the stack's own (`--worker` and `--demo-worker`), so this script starts the
other nine languages. Stopping the demo leaves the stack running.

---

## Microservices by Language

| Language | App File | Service Name | Queue | Jobs & Workflows |
|----------|----------|--------------|-------|------------------|
| **Python** | [`python/app.py`](./python/app.py) | `ai-fraud-billing-service` | `billing-python` | `FraudRiskAssessmentJob`, `SubscriptionRenewalWorkflow` |
| **TypeScript** | [`typescript/app.ts`](./typescript/app.ts) | `checkout-orchestrator-service` | `orders-typescript` | `CapturePaymentJob`, `OrderCheckoutWorkflow` |
| **Ruby** | [`ruby/app.rb`](./ruby/app.rb) | `customer-lifecycle-crm` | `crm-ruby` | `TransactionalEmailJob`, `CustomerOnboardingWorkflow` |
| **Go** | [`go/main.go`](./go/main.go) | `logistics-fulfillment-service` | `fulfillment-go` | `AllocateWarehouseShipmentJob`, `InternationalCustomsWorkflow` |
| **Rust** | [`rust/src/main.rs`](./rust/src/main.rs) | `ledger-settlement-service` | `ledger-rust` | `SettleJournalEntryJob`, `TreasuryReconciliationWorkflow` |
| **Java** | [`java/App.java`](./java/App.java) | `risk-compliance-kyc-service` | `compliance-java` | `SanctionsScreeningJob`, `MerchantKycVerificationWorkflow` |
| **PHP** | [`php/app.php`](./php/app.php) | `invoice-vat-pdf-service` | `invoicing-php` | `GenerateVatInvoicePdfJob`, `MonthlyTaxFilingWorkflow` |
| **.NET** | [`dotnet/Program.cs`](./dotnet/Program.cs) | `erp-inventory-sync-service` | `erp-dotnet` | `SyncNetSuiteInventoryJob`, `PurchaseOrderReplenishmentWorkflow` |
| **Elixir** | [`elixir/app.exs`](./elixir/app.exs) | `reporting-service` | `reporting-elixir` | `RenderReportJob` (`reports.render`), `MonthlyCloseReportWorkflow` |
| **Crystal** | [`../../src/demo_worker.cr`](../../src/demo_worker.cr) | `core-workflow-engine` | `wf_activities`, `default`, `critical`, `mailers` | `Demo::OrderFulfilment`, `Demo::LedgerClose`, `EmailJob`, `TestJob`, `FailJob` |
