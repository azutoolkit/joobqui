use joobq::{json, ExecutionContext, JobDef, JoobQClient, Value, Worker};
use std::env;

fn main() {
    let welcome_email = JobDef::new("welcome.email", "default", |payload: Value, _ctx: &ExecutionContext| {
        println!("Welcome email sent to {}", payload["to"].as_str().unwrap_or_default());
        Ok(json!({ "sent_to": payload["to"] }))
    });

    let gateway_url = env::var("JOOBQ_GATEWAY_URL").expect("JOOBQ_GATEWAY_URL is not set");
    let token = env::var("JOOBQ_SDK_TOKEN").expect("JOOBQ_SDK_TOKEN is not set");
    let client = JoobQClient::new(gateway_url, token);
    let worker = Worker::new(client, "welcome-worker-1", vec!["default".to_string()]).register_job(welcome_email);
    if let Err(error) = worker.run() {
        eprintln!("{error}");
    }
}
