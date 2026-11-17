#!/usr/bin/env python3
"""
Acme Commerce — Polyglot Workload Producer & Multi-Runtime Worker Simulator
1. Runs protocol-accurate worker loops for languages whose native runtime is not installed locally
   (Rust, Java, PHP, .NET) so all 10 supported languages appear live in `/ui/workers` and `/ui/queues`.
2. Continuously simulates real-world customer traffic (jobs, chained pipelines, delayed jobs, and
   multi-step durable workflows with checkpoints + occasional cross-language stacktrace failures).
"""

from __future__ import annotations
import json
import os
import random
import signal
import socket
import sys
import threading
import time
import urllib.request
from pathlib import Path
from typing import Any, Dict, List

ROOT_DIR = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT_DIR / "sdks" / "python"))

from joobq import JoobQClient  # noqa: E402

GATEWAY_URL = os.environ.get("JOOBQ_GATEWAY_URL", "http://127.0.0.1:8080").rstrip("/")
SDK_TOKEN = os.environ.get("JOOBQUI_SDK_TOKEN", "demo-polyglot-sdk-token")
STOP_EVENT = threading.Event()

TENANTS = [
    {"tenant_id": "acme-enterprise", "region": "us-east-1", "tier": "enterprise"},
    {"tenant_id": "nordic-fintech", "region": "eu-north-1", "tier": "enterprise"},
    {"tenant_id": "pacifica-retail", "region": "ap-northeast-1", "tier": "growth"},
    {"tenant_id": "velocity-logistics", "region": "eu-central-1", "tier": "scale"},
    {"tenant_id": "veridian-health", "region": "us-west-2", "tier": "enterprise"},
]


def gateway_post(path: str, body: Dict[str, Any]) -> Dict[str, Any]:
    req = urllib.request.Request(
        f"{GATEWAY_URL}{path}",
        data=json.dumps(body).encode("utf-8"),
        headers={
            "Authorization": f"Bearer {SDK_TOKEN}",
            "Content-Type": "application/json",
        },
        method="POST",
    )
    with urllib.request.urlopen(req, timeout=15) as resp:
        return json.loads(resp.read().decode("utf-8"))


# Language-specific worker definitions for Rust, Java, PHP, and .NET
ADDITIONAL_RUNTIMES = [
    {
        "sdk_language": "rust",
        "sdk_version": "0.1.0",
        "worker_id": f"rs-ledger-core-{os.getpid() + 101}",
        "service_name": "ledger-settlement-service",
        "team": "payments-fintech",
        "queue": "ledger-rust",
        "concurrency": 8,
        "rss_kb": 18_420,
        "cpu_pct": 1.8,
        "job_type": "SettleJournalEntryJob",
        "workflow_name": "TreasuryReconciliationWorkflow",
        "steps": [
            ("lock-escrow-account", lambda p, c: {"escrow_tx": f"tx_rs_{random.randint(10000,99999)}", "locked": True}),
            ("post-double-entry-ledger", lambda p, c: {"journal_id": f"jnl_{random.randint(1000,9999)}", "balanced": True}),
            ("release-merchant-settlement", lambda p, c: {"payout_status": "settled", "currency": "USD"}),
        ],
        "error_class": "ledger_core::JournalBalanceError",
        "error_message": "unbalanced double-entry journal: debit(125000) != credit(124950) on escrow account",
        "stack_frames": [
            {"file": "examples/polyglot-demo/rust/src/main.rs", "line": 22, "function": "acme_ledger::LedgerApp::post_journal_entry"},
            {"file": "examples/polyglot-demo/rust/src/main.rs", "line": 37, "function": "acme_ledger::handle_treasury_workflow"},
            {"file": "sdks/rust/src/lib.rs", "line": 75, "function": "joobq::ExecutionContext::step"},
        ],
    },
    {
        "sdk_language": "java",
        "sdk_version": "0.1.0",
        "worker_id": f"java-kyc-compliance-{os.getpid() + 202}",
        "service_name": "risk-compliance-kyc-service",
        "team": "platform-trust",
        "queue": "compliance-java",
        "concurrency": 6,
        "rss_kb": 214_800,
        "cpu_pct": 4.2,
        "job_type": "SanctionsScreeningJob",
        "workflow_name": "MerchantKycVerificationWorkflow",
        "steps": [
            ("verify-corporate-registry", lambda p, c: {"ubo_verified": True, "jurisdiction": p.get("country", "GB")}),
            ("ofac-eu-sanctions-screen", lambda p, c: {"watchlist": "OFAC-2026.11", "hits": 0, "cleared": True}),
            ("issue-compliance-certificate", lambda p, c: {"cert_id": f"kyc_{random.randint(10000,99999)}", "tier": "tier-1"}),
        ],
        "error_class": "io.acme.compliance.SanctionsWatchlistHitException",
        "error_message": "OFAC SDN watchlist potential match (score=0.96) requires manual compliance officer review",
        "stack_frames": [
            {"file": "examples/polyglot-demo/java/App.java", "line": 14, "function": "App$KycComplianceApp.screenEntity"},
            {"file": "examples/polyglot-demo/java/App.java", "line": 42, "function": "App.lambda$main$1"},
            {"file": "sdks/java/src/main/java/io/joobq/JoobQClient.java", "line": 63, "function": "io.joobq.JoobQClient$ExecutionContext.step"},
        ],
    },
    {
        "sdk_language": "php",
        "sdk_version": "0.1.0",
        "worker_id": f"php-vat-invoicing-{os.getpid() + 303}",
        "service_name": "invoice-vat-pdf-service",
        "team": "payments-fintech",
        "queue": "invoicing-php",
        "concurrency": 4,
        "rss_kb": 46_200,
        "cpu_pct": 2.5,
        "job_type": "GenerateVatInvoicePdfJob",
        "workflow_name": "MonthlyTaxFilingWorkflow",
        "steps": [
            ("validate-eu-vies-vat-id", lambda p, c: {"vat_valid": True, "country": p.get("country", "DE")}),
            ("render-pdfa-invoice", lambda p, c: {"pdf_key": f"s3://acme-invoices/{c.get('tenant_id', 'acme')}/inv.pdf"}),
            ("submit-tax-authority-ledger", lambda p, c: {"declaration_id": f"VIES-{random.randint(100000,999999)}"}),
        ],
        "error_class": "Acme\\Invoicing\\ViesVatValidationException",
        "error_message": "EU VIES SOAP gateway rejected VAT identification number DE999999999",
        "stack_frames": [
            {"file": "examples/polyglot-demo/php/app.php", "line": 24, "function": "VatInvoiceApp->renderInvoicePdf"},
            {"file": "examples/polyglot-demo/php/app.php", "line": 53, "function": "{closure}"},
            {"file": "sdks/php/src/JoobQClient.php", "line": 291, "function": "JoobQ\\JoobQWorker->processTask"},
        ],
    },
    {
        "sdk_language": "dotnet",
        "sdk_version": "0.1.0",
        "worker_id": f"dotnet-erp-sync-{os.getpid() + 404}",
        "service_name": "erp-inventory-sync-service",
        "team": "supply-chain-ops",
        "queue": "erp-dotnet",
        "concurrency": 6,
        "rss_kb": 92_400,
        "cpu_pct": 3.1,
        "job_type": "SyncNetSuiteInventoryJob",
        "workflow_name": "PurchaseOrderReplenishmentWorkflow",
        "steps": [
            ("check-warehouse-safety-stock", lambda p, c: {"sku": p.get("sku", "SKU-PRO-01"), "reorder_needed": True}),
            ("create-sap-purchase-order", lambda p, c: {"po_number": f"PO-{random.randint(400000,499999)}", "units": 250}),
            ("notify-supplier-edi", lambda p, c: {"edi_850_ack": True, "lead_time_days": 5}),
        ],
        "error_class": "System.InvalidOperationException",
        "error_message": "SAP RFC BAPI_MATERIAL_AVAILABILITY lock conflict on plant=1000 material=SKU-DEADLOCK-ERR",
        "stack_frames": [
            {"file": "examples/polyglot-demo/dotnet/Program.cs", "line": 19, "function": "Acme.ErpSync.ErpSyncApp.SyncSkuInventoryAsync"},
            {"file": "examples/polyglot-demo/dotnet/Program.cs", "line": 59, "function": "Acme.ErpSync.Program.Main"},
            {"file": "sdks/dotnet/JoobQClient.cs", "line": 60, "function": "JoobQ.ExecutionContext.StepAsync"},
        ],
    },
]


def run_runtime_worker(spec: Dict[str, Any]) -> None:
    host = socket.gethostname()
    worker_id = spec["worker_id"]
    queue = spec["queue"]
    lang = spec["sdk_language"]

    def register(active: int = 0) -> None:
        gateway_post("/api/v1/sdk/workers/register", {
            "worker_id": worker_id,
            "sdk_language": lang,
            "sdk_version": spec["sdk_version"],
            "service_name": spec["service_name"],
            "team": spec.get("team"),
            "host": host,
            "pid": os.getpid(),
            "task_queues": [queue],
            "concurrency": spec["concurrency"],
            "active_leases": active,
            "rss_kb": spec["rss_kb"] + random.randint(-512, 512),
            "cpu_pct": round(spec["cpu_pct"] + random.uniform(-0.6, 1.2), 1),
            "poll_latency_ms": round(random.uniform(1.2, 6.8), 2),
            "delivery_mode": "poll",
        })

    while not STOP_EVENT.is_set():
        try:
            register(0)
            break
        except Exception:
            time.sleep(0.5)

    print(f"[{lang}] Started {spec['service_name']} worker={worker_id} queues=['{queue}']", flush=True)
    last_hb = time.time()

    while not STOP_EVENT.is_set():
        try:
            if time.time() - last_hb > 8.0:
                register(0)
                last_hb = time.time()

            res = gateway_post("/api/v1/sdk/tasks/poll", {
                "worker_id": worker_id,
                "task_queues": [queue],
                "max_tasks": 3,
                "timeout_ms": 0,
                "lease_ttl_ms": 30000,
            })
            tasks = res.get("tasks", [])
            if not tasks:
                time.sleep(0.35)
                continue

            for task in tasks:
                token = task["lease_token"]
                payload = task.get("payload") or {}
                ctx = task.get("context") or {}
                checkpoints = dict(task.get("checkpoints") or {})
                time.sleep(random.uniform(0.03, 0.09))

                if isinstance(payload, dict) and payload.get("simulate_error"):
                    # Record partial checkpoints before failing if workflow
                    if task.get("kind") == "workflow" and spec["steps"]:
                        first_id, first_fn = spec["steps"][0]
                        checkpoints[first_id] = first_fn(payload, ctx)
                    raw_trace = "\n".join(
                        f"  at {f['function']} ({f['file']}:{f['line']})" for f in spec["stack_frames"]
                    )
                    gateway_post(f"/api/v1/sdk/tasks/{token}/fail", {
                        "worker_id": worker_id,
                        "error_class": spec["error_class"],
                        "error_message": spec["error_message"],
                        "retryable": bool(payload.get("retryable", False)),
                        "sdk_language": lang,
                        "stack_frames": spec["stack_frames"],
                        "raw_stacktrace": f"{spec['error_class']}: {spec['error_message']}\n{raw_trace}",
                        "checkpoints": checkpoints,
                    })
                else:
                    if task.get("kind") == "workflow":
                        for step_id, step_fn in spec["steps"]:
                            if step_id not in checkpoints:
                                checkpoints[step_id] = step_fn(payload if isinstance(payload, dict) else {}, ctx)
                    output = {
                        "service": spec["service_name"],
                        "sdk_language": lang,
                        "tenant_id": ctx.get("tenant_id", "acme-enterprise"),
                        "processed_at": int(time.time() * 1000),
                        "checkpoints_completed": list(checkpoints.keys()),
                    }
                    gateway_post(f"/api/v1/sdk/tasks/{token}/complete", {
                        "worker_id": worker_id,
                        "output": output,
                        "checkpoints": checkpoints,
                    })
        except Exception:
            time.sleep(0.5)


def run_traffic_producer() -> None:
    client = JoobQClient(gateway_url=GATEWAY_URL, token=SDK_TOKEN)
    counter = 1000

    # Seed initial delayed jobs so `/ui/jobs?state=delayed` and the Delayed counter have live items immediately
    for i in range(4):
        tenant = random.choice(TENANTS)
        try:
            client.enqueue_job(
                "crm-ruby",
                "TransactionalEmailJob",
                {"template": "trial_expiring_reminder", "days_left": 3, "batch": i + 1},
                context=tenant,
                delay_ms=120_000 + i * 30_000,
            )
            client.enqueue_job(
                "invoicing-php",
                "GenerateVatInvoicePdfJob",
                {"order_id": f"ord_sched_{i + 1}", "amount_cents": 29900, "country": "DE"},
                context=tenant,
                delay_ms=180_000 + i * 30_000,
            )
        except Exception:
            pass

    print("[producer] Enqueuing continuous polyglot jobs & workflows across all 9 languages...", flush=True)

    while not STOP_EVENT.is_set():
        counter += 1
        tenant = random.choice(TENANTS)
        trace_ctx = {
            **tenant,
            "traceparent": f"00-{random.getrandbits(128):032x}-{random.getrandbits(64):016x}-01",
            "request_id": f"req_{counter}_{random.randint(100, 999)}",
        }
        order_id = f"ord_{counter}"

        try:
            # 1. Trigger the 4-language e-commerce pipeline:
            #    Python (Fraud) -> TypeScript (Payment Capture) -> Go (Warehouse Shipment) -> Ruby (Confirmation Email)
            fail_py = (counter % 17 == 0)
            client.enqueue_job(
                "billing-python",
                "FraudRiskAssessmentJob",
                {
                    "order_id": order_id,
                    "amount_cents": random.choice([4900, 12900, 29900, 89900]),
                    "currency": "USD",
                    "country": "NG" if fail_py else random.choice(["US", "DE", "GB", "JP"]),
                    "simulate_decline": fail_py,
                    "chain_downstream": not fail_py,
                },
                context=trace_ctx,
                max_retries=0 if fail_py else 2,
            )

            # 2. Enqueue jobs onto Rust, Java, PHP, and .NET microservice queues
            for spec in ADDITIONAL_RUNTIMES:
                inject_err = (counter % 19 == 0 and spec["sdk_language"] in {"rust", "java", "php", "dotnet"})
                client.enqueue_job(
                    spec["queue"],
                    spec["job_type"],
                    {
                        "order_id": order_id,
                        "sku": f"SKU-{random.randint(100, 999)}",
                        "amount_cents": random.randint(2500, 150000),
                        "country": random.choice(["US", "DE", "GB", "FR"]),
                        "simulate_error": inject_err,
                        "retryable": False,
                    },
                    context=trace_ctx,
                    max_retries=0 if inject_err else 2,
                )

            # 2b. The Elixir worker is a real one (examples/polyglot-demo/elixir), so this only feeds its queue
            client.enqueue_job(
                "reporting-elixir",
                "reports.render",
                {"report": random.choice(["daily_revenue", "refund_summary", "tax_ledger"]), "simulate_error": counter % 23 == 0},
                context=trace_ctx,
                max_retries=0 if counter % 23 == 0 else 2,
            )

            # 3. Every other tick, start durable multi-step workflows across Python, TypeScript, Ruby, Go, Rust, Java, PHP, .NET
            if counter % 2 == 0:
                wf_choices = [
                    ("SubscriptionRenewalWorkflow", "billing-python", {"subscription_id": f"sub_{counter}", "amount_cents": 49900}),
                    ("OrderCheckoutWorkflow", "orders-typescript", {"order_id": order_id, "sku": "SKU-PRO-CONSOLE", "amount_cents": 24900}),
                    ("CustomerOnboardingWorkflow", "crm-ruby", {"tenant_id": tenant["tenant_id"], "plan": "enterprise"}),
                    ("InternationalCustomsWorkflow", "fulfillment-go", {"order_id": order_id, "destination": "DE"}),
                    ("TreasuryReconciliationWorkflow", "ledger-rust", {"batch_id": f"batch_{counter}", "simulate_error": counter % 22 == 0}),
                    ("MerchantKycVerificationWorkflow", "compliance-java", {"merchant_id": f"merch_{counter}", "country": "GB", "simulate_error": counter % 26 == 0}),
                    ("MonthlyTaxFilingWorkflow", "invoicing-php", {"period": "2026-11", "country": "DE"}),
                    ("PurchaseOrderReplenishmentWorkflow", "erp-dotnet", {"sku": "SKU-ENTERPRISE-NODE", "simulate_error": counter % 30 == 0}),
                    ("MonthlyCloseReportWorkflow", "reporting-elixir", {"period": "2026-11"}),
                ]
                wf_name, wf_queue, wf_input = wf_choices[(counter // 2) % len(wf_choices)]
                client.start_workflow(
                    wf_name,
                    wf_input,
                    context=trace_ctx,
                    workflow_id=f"wf-{wf_queue.split('-')[-1]}-{counter}-{random.randint(100,999)}",
                )
        except Exception as exc:
            print(f"[producer] warning: {exc}", flush=True)

        time.sleep(1.25)


def main() -> None:
    def handle_sig(signum, frame):
        STOP_EVENT.set()
        sys.exit(0)

    signal.signal(signal.SIGINT, handle_sig)
    signal.signal(signal.SIGTERM, handle_sig)

    threads: List[threading.Thread] = []
    # The Rust, Java, PHP and .NET demo apps are real SDK workers now (script/polyglot-demo starts them); stand-ins that
    # register under their names run only on request.
    for spec in (ADDITIONAL_RUNTIMES if os.environ.get("POLYGLOT_FAKE_RUNTIMES") == "1" else []):
        t = threading.Thread(target=run_runtime_worker, args=(spec,), daemon=True)
        t.start()
        threads.append(t)

    run_traffic_producer()


if __name__ == "__main__":
    main()
