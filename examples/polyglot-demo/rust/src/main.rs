// Acme Commerce — Double-Entry Ledger Settlement Microservice (Rust SDK)
// Demonstrates the unified JoobQ Job & Workflow DSL (`JobDef::new`, `Workflow::new`, `retry_policy`,
// `Compensation::new`, `input`, `output`) and the worker loop (`Worker::run`) inside a Rust ledger application.

use joobq::{json, output, retry_policy, Compensation, Error, ExecutionContext, JobDef, JoobQClient, StepOptions, Value, Worker, Workflow};
use std::env;
use std::sync::LazyLock;

pub struct LedgerApp {
    pub service_name: String,
    pub ledger_book: String,
    pub settlement_currency: String,
}

impl LedgerApp {
    pub fn post_journal_entry(&self, account_id: &str, amount_cents: i64) -> joobq::Result<Value> {
        if amount_cents < 0 {
            return Err(Error::non_retryable(format!("unbalanced debit/credit entry for account {}", account_id)));
        }
        Ok(json!({"book": self.ledger_book, "account": account_id, "amount_cents": amount_cents,
                  "currency": self.settlement_currency, "status": "posted"}))
    }

    pub fn reverse_journal_entry(&self, account_id: &str) -> joobq::Result<Value> {
        Ok(json!({"account": account_id, "status": "reversed"}))
    }
}

/// The application, built once when the process boots. The worker runs inside it, so handlers use it directly.
static APP: LazyLock<LedgerApp> = LazyLock::new(|| LedgerApp {
    service_name: "ledger-settlement-service".to_string(),
    ledger_book: "acme-general-ledger-v2".to_string(),
    settlement_currency: "USD".to_string(),
});

type Ctx = ExecutionContext;

fn tenant(ctx: &Ctx) -> String {
    ctx.context.get("tenant_id").and_then(|v| v.as_str()).unwrap_or("acme-treasury").to_string()
}

pub fn build_ledger_job() -> JobDef {
    JobDef::new("SettleJournalEntryJob", "ledger-rust", |payload: Value, ctx: &Ctx| {
        if payload["simulate_error"] == true {
            return Err(Error::non_retryable(format!("ledger out of balance for order {}", payload["order_id"])));
        }
        let amount = payload["amount_cents"].as_i64().unwrap_or(125_000);
        APP.post_journal_entry(&format!("settlement:{}", tenant(ctx)), amount)
    })
    .retries(3)
    .encrypted_fields(vec!["iban".to_string()])
}

pub fn build_treasury_workflow() -> Workflow {
    Workflow::new("TreasuryReconciliationWorkflow")
        .task_queue("ledger-rust")
        .step_with(
            "lock-escrow-account",
            |_inp: Value, ctx: &Ctx| APP.post_journal_entry(&format!("escrow:{}", tenant(ctx)), 125_000),
            StepOptions {
                retry: Some(retry_policy(3, 500, 2.0, 10_000)),
                compensate: Some(Compensation::new(|_inp: Value, _ctx: &Ctx| APP.reverse_journal_entry("escrow"), Some(output("lock-escrow-account", None)))),
                ..Default::default()
            },
        )
        .step("credit-merchant-payout", |_inp: Value, ctx: &Ctx| APP.post_journal_entry(&format!("payout:{}", tenant(ctx)), 125_000))
}

fn main() {
    let gateway_url = env::var("JOOBQ_GATEWAY_URL").unwrap_or_else(|_| "http://127.0.0.1:8080".to_string());
    let token = env::var("JOOBQUI_SDK_TOKEN").unwrap_or_else(|_| "demo-polyglot-sdk-token".to_string());
    let worker_id = env::var("JOOBQ_WORKER_ID").unwrap_or_else(|_| "rs-ledger-core-01".to_string());

    let mut client = JoobQClient::new(gateway_url, token);
    client.service_name = Some("ledger-settlement-service".to_string());
    client.team = Some(env::var("JOOBQ_TEAM").unwrap_or_else(|_| "payments-fintech".to_string()));
    println!("[rust] {} ({}) polling ledger-rust", APP.service_name, worker_id);
    let worker = Worker::new(client, worker_id, vec!["ledger-rust".to_string()])
        .register_job(build_ledger_job())
        .register_workflow(build_treasury_workflow());
    if let Err(e) = worker.run() {
        eprintln!("[rust] worker stopped: {}", e);
    }
}
