// Acme Commerce — Double-Entry Ledger Settlement Microservice (Rust SDK)
// Demonstrates the unified JoobQ Job & Workflow DSL (`JobDef::new`, `Workflow::new`,
// `retry_policy`, `Compensation::new`, `input`, `output`) inside a Rust financial ledger application.

use joobq::{retry_policy, output, Compensation, ExecutionContext, JobDef, JoobQClient, LeasedTask, Workflow};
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
            return Err(format!("unbalanced debit/credit entry for account {}", account_id));
        }
        Ok(format!(
            "{{\"book\":\"{}\",\"account\":\"{}\",\"amount_cents\":{},\"currency\":\"{}\",\"status\":\"posted\"}}",
            self.ledger_book, account_id, amount_cents, self.settlement_currency
        ))
    }

    pub fn reverse_journal_entry(&self, account_id: &str) -> Result<String, String> {
        Ok(format!("{{\"account\":\"{}\",\"status\":\"reversed\"}}", account_id))
    }
}

pub fn build_ledger_job() -> JobDef<LedgerApp> {
    JobDef::new("SettleLedgerBatchJob", "ledger-rust", |_payload: &str, ctx: &mut ExecutionContext<LedgerApp>| {
        let tenant_id = ctx
            .context
            .get("tenant_id")
            .cloned()
            .unwrap_or_else(|| "acme-treasury".to_string());
        ctx.app.post_journal_entry(&format!("settlement:{}", tenant_id), 125_000)
    })
    .retries(3)
    .encrypted_fields(vec!["iban".to_string()])
}

pub fn build_treasury_workflow() -> Workflow<LedgerApp> {
    Workflow::new("TreasuryReconciliationWorkflow")
        .version(1)
        .timeout_ms(900_000)
        .task_queue("ledger-rust")
        .step(
            "lock-escrow-account",
            |_inp, ctx| {
                let tenant_id = ctx
                    .context
                    .get("tenant_id")
                    .cloned()
                    .unwrap_or_else(|| "acme-treasury".to_string());
                ctx.app.post_journal_entry(&format!("escrow:{}", tenant_id), 125_000)
            },
            Some(retry_policy(3, 500, 2.0, 10_000)),
            Some(Compensation::new(
                |_inp: &str, ctx: &mut ExecutionContext<LedgerApp>| ctx.app.reverse_journal_entry("escrow"),
                Some(output("lock-escrow-account", None)),
            )),
        )
        .step(
            "credit-merchant-payout",
            |_inp, ctx| {
                let tenant_id = ctx
                    .context
                    .get("tenant_id")
                    .cloned()
                    .unwrap_or_else(|| "acme-treasury".to_string());
                ctx.app.post_journal_entry(&format!("payout:{}", tenant_id), 125_000)
            },
            None,
            None,
        )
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
    let wf = build_treasury_workflow();
    let sample_task = LeasedTask {
        lease_token: "demo-lease".to_string(),
        kind: "workflow".to_string(),
        id: "wf-treasury-demo".to_string(),
        queue: "ledger-rust".to_string(),
        name: wf.name.clone(),
        attempt: 1,
        max_retries: 3,
        payload_json: "{\"batch_id\":\"batch_01\"}".to_string(),
        context: HashMap::from([("tenant_id".to_string(), "acme-eu".to_string())]),
        workflow_id: Some("wf-treasury-demo".to_string()),
        step_id: None,
        checkpoints: HashMap::new(),
        lease_until_ms: 0,
    };

    let mut ctx = ExecutionContext::new(app.clone(), sample_task, &worker_id);
    let result = wf.execute("{\"batch_id\":\"batch_01\"}", &mut ctx).unwrap();
    println!(
        "[rust] {} ({}) ready -> endpoint={} sample={}",
        app.service_name,
        worker_id,
        client.endpoint("/api/v1/sdk/tasks/poll"),
        result
    );
}
