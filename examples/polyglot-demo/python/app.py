#!/usr/bin/env python3
"""
Acme Commerce — AI Fraud & Subscription Billing Microservice (Python SDK)
Demonstrates the unified JoobQ Job & Workflow DSL (`Job`, `workflow`, `step`, `input`, `output`,
`retry_policy`, `compensation`, `NonRetryableError`, `worker.register_job`, `worker.register_workflow`)
mirroring `JoobQ::Job` and `JoobQPro::Workflows::DSL`.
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

from joobq import (  # noqa: E402
    ExecutionContext,
    Job,
    JoobQClient,
    JoobQWorker,
    NonRetryableError,
    compensation,
    input,
    output,
    retry_policy,
    workflow,
)


class PaymentGatewayDeclinedError(NonRetryableError):
    """Permanent card network decline or high-risk rejection (non-retryable)."""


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
class BillingApp:
    """The application's own services (DB pool, Stripe client, ML model), built once at boot."""

    service_name: str
    region: str
    fraud_engine: FraudEngine
    tenant_id: str = "global"

    def for_tenant(self, tenant_id: str) -> "BillingApp":
        return BillingApp(
            service_name=self.service_name,
            region=self.region,
            fraud_engine=self.fraud_engine,
            tenant_id=tenant_id,
        )


# The application, booted when the process starts. The worker runs inside it, so handlers use it directly.
APP = BillingApp(
    service_name="ai-fraud-billing-service",
    region=os.environ.get("APP_REGION", "us-east-1"),
    fraud_engine=FraudEngine(),
)


def tenant_app(ctx: ExecutionContext) -> BillingApp:
    """The services scoped to the tenant the producer attached to this job (`ctx.context`)."""
    return APP.for_tenant(str(ctx.context.get("tenant_id", "acme-enterprise")))


def evaluate_charge_risk(app: BillingApp, payload: Dict[str, Any]) -> Dict[str, Any]:
    amount = int(payload.get("amount_cents", 4900))
    country = str(payload.get("country", "US"))
    verdict = app.fraud_engine.score_transaction(app.tenant_id, amount, country)
    if payload.get("simulate_decline") or verdict["risk_score"] > 0.90:
        raise PaymentGatewayDeclinedError(
            f"Issuer declined charge of ${amount / 100:.2f} for tenant={app.tenant_id} "
            f"(risk_score={verdict['risk_score']}, model={verdict['model']})"
        )
    return verdict


# 1. Declarative Job Definition (mirrors `JoobQ::Job`)
class FraudRiskAssessmentJob(Job):
    queue = "billing-python"
    retries = 3
    encrypted_fields = ["card_last4"]

    @staticmethod
    def perform(payload: Dict[str, Any], ctx: ExecutionContext) -> Dict[str, Any]:
        app = tenant_app(ctx)
        verdict = evaluate_charge_risk(app, payload)
        order_id = payload.get("order_id", f"ord_{int(time.time())}")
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
            "tenant_id": app.tenant_id,
        }


# 2. Declarative Workflow Definition (mirrors `JoobQPro::Workflows::DSL`)
SubscriptionRenewalWorkflow = (
    workflow("SubscriptionRenewalWorkflow", version=1, timeout_ms=900_000, task_queue="billing-python")
    .step(
        "ml-fraud-screen",
        lambda inp, ctx: evaluate_charge_risk(
            tenant_app(ctx),
            {"amount_cents": inp.get("amount_cents") or 49900, "country": "US"},
        ),
        input={"subscription_id": input("subscription_id"), "amount_cents": input("amount_cents")},
        retry=retry_policy(attempts=3, initial_ms=500, backoff=2.0),
    )
    .step(
        "charge-recurring-invoice",
        lambda inp, ctx: {
            "charge_id": f"ch_{inp.get('subscription_id') or 'sub_99'}_{random.randint(1000, 9999)}",
            "amount_cents": int(inp.get("amount_cents") or 49900),
            "risk_score": inp.get("risk_score"),
            "captured": True,
        },
        input={
            "subscription_id": input("subscription_id"),
            "amount_cents": input("amount_cents"),
            "risk_score": output("ml-fraud-screen", "risk_score"),
        },
        compensate=compensation(
            lambda inp, ctx: {"refunded_charge_id": inp.get("charge_id"), "status": "refunded"},
            input=output("charge-recurring-invoice"),
        ),
    )
    .step(
        "enqueue-crm-receipt",
        lambda inp, ctx: ctx.enqueue_job(
            "crm-ruby",
            "TransactionalEmailJob",
            {
                "template": "subscription_renewed",
                "subscription_id": inp.get("subscription_id") or "sub_99",
                "charge_id": inp.get("charge_id"),
                "amount_cents": inp.get("amount_cents") or 49900,
            },
        ),
        input={
            "subscription_id": input("subscription_id"),
            "amount_cents": input("amount_cents"),
            "charge_id": output("charge-recurring-invoice", "charge_id"),
        },
    )
)


def main() -> None:
    gateway_url = os.environ.get("JOOBQ_GATEWAY_URL", "http://127.0.0.1:8080")
    sdk_token = os.environ.get("JOOBQUI_SDK_TOKEN", "demo-polyglot-sdk-token")
    worker_id = os.environ.get("JOOBQ_WORKER_ID", f"py-fraud-billing-{os.getpid()}")

    client = JoobQClient(
        gateway_url=gateway_url,
        token=sdk_token,
        context_provider=lambda: {
            "origin_service": APP.service_name,
            "region": APP.region,
        },
    )

    worker = JoobQWorker(
        client=client,
        worker_id=worker_id,
        concurrency=6,
        service_name="ai-fraud-billing-service",
        team=os.environ.get("JOOBQ_TEAM", "payments-fintech"),
    )

    worker.use(lambda ctx, next_fn: (ctx.heartbeat(30_000), next_fn())[1])
    worker.register_job(FraudRiskAssessmentJob)
    worker.register_workflow(SubscriptionRenewalWorkflow)

    def shutdown_handler(signum, frame):
        worker._running = False
        try:
            client.deregister_worker(worker_id)
        except Exception:
            pass
        sys.exit(0)

    signal.signal(signal.SIGINT, shutdown_handler)
    signal.signal(signal.SIGTERM, shutdown_handler)

    print(f"[python] Starting {APP.service_name} worker={worker_id} queues={worker.task_queues}", flush=True)
    worker.start(poll_interval_sec=0.35)


if __name__ == "__main__":
    main()
