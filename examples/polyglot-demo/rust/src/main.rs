// Acme Commerce — Double-Entry Ledger Settlement Microservice (Rust SDK)
// Demonstrates `ExecutionContext<LedgerApp>`, `ctx.step(...)` checkpoints, and `JoobQClient`
// inside a Rust financial ledger application.

use joobq::{ExecutionContext, JoobQClient, LeasedTask};
use std::collections::HashMap;
use std::env;
use std::sync::Arc;

pub struct LedgerApp {
    pub service_name: String,
    pub ledger_book: String,
    pub settlement_currency: String,
}

impl LedgerApp {
    pub fn post_journal_entry(&self, account_id: &str, amount_cents: i64) -> Result<String, String> {
        if amount_cents < 0 {
            return Err(format!(" unbalanced debit/credit entry for account {}", account_id));
        }
        Ok(format!(
            "{{\"book\":\"{}\",\"account\":\"{}\",\"amount_cents\":{},\"currency\":\"{}\",\"status\":\"posted\"}}",
            self.ledger_book, account_id, amount_cents, self.settlement_currency
        ))
    }
}

pub fn handle_treasury_workflow(task: LeasedTask, app: Arc<LedgerApp>, worker_id: &str) -> Result<String, String> {
    let mut ctx = ExecutionContext::new(app.clone(), task, worker_id);
    let tenant_id = ctx
        .context
        .get("tenant_id")
        .cloned()
        .unwrap_or_else(|| "acme-treasury".to_string());

    let debit = ctx.step("lock-escrow-account", || {
        app.post_journal_entry(&format!("escrow:{}", tenant_id), 125_000)
    })?;

    let credit = ctx.step("credit-merchant-payout", || {
        app.post_journal_entry(&format!("payout:{}", tenant_id), 125_000)
    })?;

    Ok(format!("{{\"debit\":{},\"credit\":{}}}", debit, credit))
}

fn main() {
    let gateway_url = env::var("JOOBQ_GATEWAY_URL").unwrap_or_else(|_| "http://127.0.0.1:8080".to_string());
    let token = env::var("JOOBQUI_SDK_TOKEN").unwrap_or_else(|_| "demo-polyglot-sdk-token".to_string());
    let worker_id = env::var("JOOBQ_WORKER_ID").unwrap_or_else(|_| "rs-ledger-core-01".to_string());

    let app = Arc::new(LedgerApp {
        service_name: "ledger-settlement-service".to_string(),
        ledger_book: "acme-general-ledger-v2".to_string(),
        settlement_currency: "USD".to_string(),
    });

    let client = JoobQClient::new(gateway_url, token);
    let sample_task = LeasedTask {
        lease_token: "demo-lease".to_string(),
        kind: "workflow".to_string(),
        id: "wf-treasury-demo".to_string(),
        queue: "ledger-rust".to_string(),
        name: "TreasuryReconciliationWorkflow".to_string(),
        attempt: 1,
        max_retries: 3,
        payload_json: "{\"batch_id\":\"batch_01\"}".to_string(),
        context: HashMap::from([("tenant_id".to_string(), "acme-eu".to_string())]),
        workflow_id: Some("wf-treasury-demo".to_string()),
        step_id: None,
        checkpoints: HashMap::new(),
        lease_until_ms: 0,
    };

    let result = handle_treasury_workflow(sample_task, app.clone(), &worker_id).unwrap();
    println!(
        "[rust] {} ({}) ready -> endpoint={} sample={}",
        app.service_name,
        worker_id,
        client.endpoint("/api/v1/sdk/tasks/poll"),
        result
    );
}
