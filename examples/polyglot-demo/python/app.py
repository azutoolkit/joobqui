#!/usr/bin/env python3
"""
Acme Commerce — AI Fraud & Subscription Billing Microservice (Python SDK)
Runs an embedded JoobQWorker inside a simulated Python service with dependency injection (`ctx.app`),
ambient tenant/request context propagation (`ctx.context`), and durable workflow checkpoints (`ctx.step`).
"""

from __future__ import annotations
import os
import random
import signal
import sys
import time
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Dict

# Import the generated JoobQ Python SDK
ROOT_DIR = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT_DIR / "sdks" / "python"))

from joobq import ExecutionContext, JoobQClient, JoobQWorker, LeasedTask  # noqa: E402


class PaymentGatewayDeclinedError(RuntimeError):
    """Simulated card network decline or risk rejection surfaced in the JoobQUI console."""


@dataclass
class FraudEngine:
    model_version: str = "xgboost-fraud-v4.2"

    def score_transaction(self, tenant_id: str, amount_cents: int, country: str) -> Dict[str, Any]:
        time.sleep(random.uniform(0.02, 0.06))
        risk_score = round(random.uniform(0.01, 0.28), 3)
        if amount_cents > 250_000 and country in {"NG", "RU"}:
            risk_score = 0.94
        return {
            "model": self.model_version,
            "tenant_id": tenant_id,
            "risk_score": risk_score,
            "decision": "review" if risk_score > 0.85 else "approve",
        }


@dataclass
class BillingAppContainer:
    """Simulated Python application dependency container (DB pool, Stripe client, ML model)."""

    service_name: str
    region: str
    fraud_engine: FraudEngine
    tenant_id: str = "global"

    def for_tenant(self, tenant_id: str) -> "BillingAppContainer":
        return BillingAppContainer(
            service_name=self.service_name,
            region=self.region,
            fraud_engine=self.fraud_engine,
            tenant_id=tenant_id,
        )


def evaluate_charge_risk(app: BillingAppContainer, payload: Dict[str, Any]) -> Dict[str, Any]:
    amount = int(payload.get("amount_cents", 4900))
    country = str(payload.get("country", "US"))
    verdict = app.fraud_engine.score_transaction(app.tenant_id, amount, country)
    if payload.get("simulate_decline") or verdict["risk_score"] > 0.90:
        raise PaymentGatewayDeclinedError(
            f"Issuer declined charge of ${amount / 100:.2f} for tenant={app.tenant_id} "
            f"(risk_score={verdict['risk_score']}, model={verdict['model']})"
        )
    return verdict


def main() -> None:
    gateway_url = os.environ.get("JOOBQ_GATEWAY_URL", "http://127.0.0.1:8080")
    sdk_token = os.environ.get("JOOBQUI_SDK_TOKEN", "demo-polyglot-sdk-token")
    worker_id = os.environ.get("JOOBQ_WORKER_ID", f"py-fraud-billing-{os.getpid()}")
    queues = ["billing-python"]

    app_container = BillingAppContainer(
        service_name="ai-fraud-billing-service",
        region=os.environ.get("APP_REGION", "us-east-1"),
        fraud_engine=FraudEngine(),
    )

    client = JoobQClient(
        gateway_url=gateway_url,
        token=sdk_token,
        context_provider=lambda: {
            "origin_service": app_container.service_name,
            "region": app_container.region,
        },
    )

    # Create a per-task tenant-scoped application container from `task.context["tenant_id"]`
    def tenant_scope(task: LeasedTask) -> BillingAppContainer:
        tenant = str((task.context or {}).get("tenant_id", "acme-enterprise"))
        return app_container.for_tenant(tenant)

    worker = JoobQWorker(
        client=client,
        worker_id=worker_id,
        task_queues=queues,
        app_context=app_container,
        scope_factory=tenant_scope,
        concurrency=6,
        service_name="ai-fraud-billing-service",
    )

    # Middleware: structured telemetry & lease heartbeating
    def telemetry_middleware(ctx: ExecutionContext, next_fn):
        ctx.heartbeat(30_000)
        return next_fn()

    worker.use(telemetry_middleware)

    # 1. Job Handler: FraudRiskAssessmentJob
    def handle_fraud_assessment(payload: Dict[str, Any], ctx: ExecutionContext) -> Dict[str, Any]:
        verdict = evaluate_charge_risk(ctx.app, payload)
        order_id = payload.get("order_id", f"ord_{ int(time.time()) }")
        # Chain downstream payment capture job onto the TypeScript Checkout service;
        # `ctx.enqueue_job` automatically forwards `ctx.context` (tenant_id, trace_id, user_id)!
        if payload.get("chain_downstream", True):
            ctx.enqueue_job(
                "orders-typescript",
                "CapturePaymentJob",
                {
                    "order_id": order_id,
                    "amount_cents": payload.get("amount_cents", 12900),
                    "currency": payload.get("currency", "USD"),
                    "fraud_score": verdict["risk_score"],
                },
            )
        return {
            "order_id": order_id,
            "status": "approved",
            "verdict": verdict,
            "tenant_id": ctx.app.tenant_id,
        }

    # 2. Workflow Handler: SubscriptionRenewalWorkflow
    def handle_subscription_renewal(payload: Dict[str, Any], ctx: ExecutionContext) -> Dict[str, Any]:
        sub_id = payload.get("subscription_id", "sub_enterprise_99")
        amount_cents = int(payload.get("amount_cents", 49900))

        # Durable step 1: ML Fraud check (memoized across retries via `ctx.step`)
        risk = ctx.step(
            "ml-fraud-screen",
            lambda: evaluate_charge_risk(ctx.app, {"amount_cents": amount_cents, "country": "US"}),
        )

        # Durable step 2: Charge recurring invoice on Stripe
        charge = ctx.step(
            "charge-recurring-invoice",
            lambda: {
                "charge_id": f"ch_{sub_id}_{random.randint(1000, 9999)}",
                "amount_cents": amount_cents,
                "captured": True,
            },
        )

        # Durable step 3: Notify Ruby CRM service to email the renewal receipt
        receipt = ctx.step(
            "enqueue-crm-receipt",
            lambda: ctx.enqueue_job(
                "crm-ruby",
                "TransactionalEmailJob",
                {
                    "template": "subscription_renewed",
                    "subscription_id": sub_id,
                    "charge_id": charge["charge_id"],
                    "amount_cents": amount_cents,
                },
            ),
        )

        return {
            "subscription_id": sub_id,
            "tenant_id": ctx.app.tenant_id,
            "risk_score": risk["risk_score"],
            "charge_id": charge["charge_id"],
            "receipt_jid": receipt.get("jid"),
        }

    worker.handle_job("FraudRiskAssessmentJob", handle_fraud_assessment)
    worker.handle_workflow("SubscriptionRenewalWorkflow", handle_subscription_renewal)

    def shutdown_handler(signum, frame):
        worker._running = False
        try:
            client.deregister_worker(worker_id)
        except Exception:
            pass
        sys.exit(0)

    signal.signal(signal.SIGINT, shutdown_handler)
    signal.signal(signal.SIGTERM, shutdown_handler)

    print(f"[python] Starting {app_container.service_name} worker={worker_id} queues={queues}", flush=True)
    worker.start(poll_interval_sec=0.35)


if __name__ == "__main__":
    main()
