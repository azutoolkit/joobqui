// Rust conformance worker (script/sdk-conformance, templates/sdks/CONTRACT.md).
use joobq::{gate, input, json, now_ms, output, retry_policy, update_input, BatchOptions, ChildOptions, Compensation, ContinueAsNew, EnqueueJob, EnqueueOptions, Error, ExecutionContext, JobDef, JoobQClient, ScheduleOptions, ScopeOptions, StepOptions, UpdateOptions, Value, WaitOptions, Worker, Workflow};
use sha2::{Digest, Sha256};
use std::collections::HashMap;
use std::env;
use std::sync::{Arc, Mutex};

/// The application's container: what every handler must receive.
struct App {
    marker: String,
    calls: Mutex<HashMap<String, u32>>,
    /// worker_middleware: task id -> what ran, in order.
    traces: Mutex<HashMap<String, Vec<String>>>,
}

impl App {
    fn count(&self, key: &str) -> u32 {
        let mut calls = self.calls.lock().unwrap();
        let n = calls.entry(key.to_string()).or_insert(0);
        *n += 1;
        *n
    }

    fn trace(&self, task_id: &str, mark: &str) -> Vec<String> {
        let mut traces = self.traces.lock().unwrap();
        let t = traces.entry(task_id.to_string()).or_default();
        t.push(mark.to_string());
        t.clone()
    }

    fn traced(&self, task_id: &str) -> Vec<String> {
        self.traces.lock().unwrap().get(task_id).cloned().unwrap_or_default()
    }
}

const MW_TASKS: [&str; 2] = ["conf.mw", "conf.mw_skip"];
// #region middleware

/// Outer middleware: runs first, reports what ran inside it and the output it got back.
fn m1(ctx: &Ctx, next: &dyn Fn() -> joobq::Result<Value>) -> joobq::Result<Value> {
    if !MW_TASKS.contains(&ctx.task.name.as_str()) {
        return next();
    }
    ctx.app.trace(&ctx.task.id, "m1");
    let out = next()?;
    report(ctx, "mw", &ctx.task.payload, json!({"trace": ctx.app.traced(&ctx.task.id), "output": out}))?;
    Ok(out)
}

/// Inner middleware: wraps conf.mw's output; short-circuits conf.mw_skip without calling next.
fn m2(ctx: &Ctx, next: &dyn Fn() -> joobq::Result<Value>) -> joobq::Result<Value> {
    if !MW_TASKS.contains(&ctx.task.name.as_str()) {
        return next();
    }
    ctx.app.trace(&ctx.task.id, "m2");
    if ctx.task.name == "conf.mw_skip" {
        return Ok(json!({"skipped": true}));
    }
    Ok(json!({"wrapped": next()?}))
}
// #endregion middleware

type Ctx = ExecutionContext<App>;

fn var(k: &str) -> String {
    env::var(k).unwrap_or_default()
}

fn report(ctx: &Ctx, scenario: &str, p: &Value, values: Value) -> joobq::Result<Value> {
    let mut body = json!({"scenario": scenario, "probe": p["probe"], "now_ms": now_ms()});
    if let (Some(b), Some(v)) = (body.as_object_mut(), values.as_object()) {
        b.extend(v.clone());
    }
    ctx.enqueue_job(&var("CONF_RESULTS_QUEUE"), "conf.result", body)?;
    Ok(Value::Null)
}

fn main() {
    let lang = var("CONF_LANG");
    let queue = var("CONF_QUEUE");
    let wf_queue = var("CONF_WF_QUEUE");

    // #region job-sealed
    let sealed = Arc::new(JobDef::new("conf.sealed", queue.clone(), |p: Value, ctx: &Ctx| {
        let sum = Sha256::digest(p["card_number"].as_str().unwrap_or("").as_bytes());
        report(ctx, "sealed", &p, json!({"card_sha256": sum.iter().map(|b| format!("{:02x}", b)).collect::<String>(), "enqueued_before_ms": p["enqueued_before_ms"]}))
    }).encrypted_fields(vec!["card_number".into()]));
    // #endregion job-sealed

    let producer_sealed = sealed.clone();

    let runat = Arc::new(JobDef::new("conf.runat", queue.clone(), |p: Value, ctx: &Ctx| {
        report(ctx, "runat", &p, json!({"enqueued_before_ms": p["enqueued_before_ms"]}))
    }));
    let producer_runat = runat.clone();

    let mut opt_def = JobDef::new("conf.opt", queue.clone(), |p: Value, ctx: &Ctx| {
        report(ctx, "opt", &p, json!({"tag": p["tag"]}))
    });
    opt_def.unique_ttl_ms = Some(60_000); // unique_ttl_ms lives on the JobDef; the wire body carries it with unique_key
    let opt = Arc::new(opt_def);
    let producer_opt = opt.clone();

    let sched_lang = lang.clone();
    let sched_queue = queue.clone();

    let uniqueslow = Arc::new(JobDef::new("conf.uniqueslow", queue.clone(), |p: Value, ctx: &Ctx| {
        std::thread::sleep(std::time::Duration::from_secs(2));
        report(ctx, "uniqueslow", &p, json!({"n": p["n"]}))
    }));
    let producer_unique = uniqueslow.clone();
    let reenqueue_unique = uniqueslow.clone();

    let batch_queue = queue.clone();
    let jobs: Vec<JobDef<App>> = vec![
        // #region job-define
        JobDef::new("conf.context", queue.clone(), |p: Value, ctx: &Ctx| {
            report(ctx, "context", &p, json!({"app_marker": ctx.app.marker, "tenant": ctx.context.get("tenant_id"), "x": p["x"]}))
        }),
        // #endregion job-define
        // #region job-retry
        JobDef::new("conf.retry", queue.clone(), |p: Value, ctx: &Ctx| {
            if ctx.attempt() < 3 {
                return Err(Error::new(format!("transient failure on attempt {}", ctx.attempt())));
            }
            report(ctx, "retry", &p, json!({"attempt": ctx.attempt()}))
        }).retries(3),
        JobDef::new("conf.dead", queue.clone(), |p: Value, ctx: &Ctx| report(ctx, "dead_attempt", &p, json!({})).and(Err(Error::non_retryable(format!("permanent failure {}", p["probe"].as_str().unwrap_or("")))))),
        // #endregion job-retry
        JobDef::new("conf.exhaust", queue.clone(), |p: Value, _ctx: &Ctx| Err(Error::new(format!("always failing {}", p["probe"].as_str().unwrap_or(""))))).retries(1),
        JobDef::new("conf.sealed", queue.clone(), move |p: Value, ctx: &Ctx| (sealed.handler)(p, ctx)).encrypted_fields(vec!["card_number".into()]),
        // #region job-delay
        JobDef::new("conf.produce", queue.clone(), move |p: Value, ctx: &Ctx| {
            let before = now_ms(); // before the call: the gateway counts the delay from when it receives it
            let jid = ctx.enqueue(&producer_sealed, json!({"probe": p["probe"], "card_number": p["card_number"], "enqueued_before_ms": before}), EnqueueOptions { delay_ms: 1500, ..Default::default() })?;
            report(ctx, "produce", &p, json!({"jid": jid}))
        }),
        // #endregion job-delay
        JobDef::new("conf.runat", queue.clone(), move |p: Value, ctx: &Ctx| (runat.handler)(p, ctx)),
        // #region job-run-at
        JobDef::new("conf.produce_runat", queue.clone(), move |p: Value, ctx: &Ctx| {
            let before = now_ms(); // before the call: the run_at is an absolute time the gateway schedules to
            let jid = ctx.enqueue(&producer_runat, json!({"probe": p["probe"], "enqueued_before_ms": before}), EnqueueOptions { run_at_ms: Some(before + 1500), ..Default::default() })?;
            report(ctx, "produce_runat", &p, json!({"jid": jid}))
        }),
        // #endregion job-run-at
        JobDef::new("conf.opt", queue.clone(), move |p: Value, ctx: &Ctx| (opt.handler)(p, ctx)),
        // #region job-options
        JobDef::new("conf.produce_options", queue.clone(), move |p: Value, ctx: &Ctx| {
            let key = format!("optkey-{}", p["probe"].as_str().unwrap_or(""));
            ctx.enqueue(&producer_opt, json!({"probe": p["probe"], "tag": "first"}), EnqueueOptions { expires_ms: Some(3600000), timeout_ms: Some(60000), unique_key: Some(key.clone()), ..Default::default() })?;
            ctx.enqueue(&producer_opt, json!({"probe": p["probe"], "tag": "second"}), EnqueueOptions { unique_key: Some(key.clone()), ..Default::default() })?;
            report(ctx, "produce_options", &p, json!({}))
        }),
        // #endregion job-options
        JobDef::new("conf.sched", queue.clone(), |p: Value, ctx: &Ctx| {
            report(ctx, "sched", &p, json!({}))
        }),
        // #region schedule
        JobDef::new("conf.register_sched", queue.clone(), move |p: Value, ctx: &Ctx| {
            let probe = p["probe"].as_str().unwrap_or("").to_string();
            let client = JoobQClient::new(var("JOOBQ_GATEWAY_URL"), var("JOOBQ_SDK_TOKEN"));
            let res = client.register_schedule(ScheduleOptions {
                name: format!("conf-sched-{}-{}", sched_lang, probe),
                job_type: "conf.sched".into(),
                queue: sched_queue.clone(),
                every: Some("3 seconds".into()),
                payload: Some(json!({"probe": probe})),
                ..Default::default()
            })?;
            report(ctx, "register_sched", &p, json!({"id": res["id"]}))
        }),
        // #endregion schedule
        // #region rate-limit
        JobDef::new("conf.ratelimit", queue.clone(), |p: Value, ctx: &Ctx| {
            let probe = p["probe"].as_str().unwrap_or("");
            let key = format!("rl-{}", probe);
            let client = JoobQClient::new(var("JOOBQ_GATEWAY_URL"), var("JOOBQ_SDK_TOKEN"));
            let r1 = client.rate_limit(&key, 2, 60000)?;
            let r2 = client.rate_limit(&key, 2, 60000)?;
            let r3 = client.rate_limit(&key, 2, 60000)?;
            report(ctx, "ratelimit", &p, json!({"allowed1": r1.allowed, "allowed2": r2.allowed, "allowed3": r3.allowed, "retry3": r3.retry_after_ms}))
        }),
        // #endregion rate-limit
        JobDef::new("conf.uniqueslow", queue.clone(), move |p: Value, ctx: &Ctx| (uniqueslow.handler)(p, ctx)),
        // #region job-unique-mode
        JobDef::new("conf.produce_unique", queue.clone(), move |p: Value, ctx: &Ctx| {
            let key = format!("um-{}", p["probe"].as_str().unwrap_or(""));
            ctx.enqueue(&producer_unique, json!({"probe": p["probe"], "n": 1}), EnqueueOptions { unique_key: Some(key.clone()), unique_mode: Some("until_executed".into()), ..Default::default() })?;
            ctx.enqueue(&producer_unique, json!({"probe": p["probe"], "n": 2}), EnqueueOptions { unique_key: Some(key.clone()), unique_mode: Some("until_executed".into()), ..Default::default() })?;
            report(ctx, "produce_unique", &p, json!({}))
        }),
        // #endregion job-unique-mode
        JobDef::new("conf.reenqueue_unique", queue.clone(), move |p: Value, ctx: &Ctx| {
            let key = format!("um-{}", p["probe"].as_str().unwrap_or(""));
            ctx.enqueue(&reenqueue_unique, json!({"probe": p["probe"], "n": 3}), EnqueueOptions { unique_key: Some(key.clone()), unique_mode: Some("until_executed".into()), ..Default::default() })?;
            report(ctx, "reenqueue_unique", &p, json!({}))
        }),
        JobDef::new("conf.batchmember", queue.clone(), |p: Value, _ctx: &Ctx| {
            if p["fail"].as_bool().unwrap_or(false) {
                return Err(Error::new("batch member failed on purpose"));
            }
            Ok(json!({"n": p["n"]}))
        }),
        // #region batch
        JobDef::new("conf.produce_batch", queue.clone(), move |p: Value, ctx: &Ctx| {
            let member = |n: i64| EnqueueJob {
                queue: batch_queue.clone(), job_type: "conf.batchmember".into(),
                payload: json!({"probe": p["probe"], "n": n, "fail": n == 3}), max_retries: 0, ..Default::default()
            };
            let done = EnqueueJob { queue: batch_queue.clone(), job_type: "conf.batchdone".into(), payload: json!({"probe": p["probe"]}), ..Default::default() };
            let res = ctx.create_batch(vec![member(1), member(2), member(3)], BatchOptions {
                on_complete: Some(done.clone()), on_failure: Some(done),
                description: Some(format!("conformance {}", p["probe"].as_str().unwrap_or(""))), ..Default::default()
            })?;
            report(ctx, "produce_batch", &p, json!({"batch_id": res.batch_id, "total": res.total}))
        }),
        JobDef::new("conf.batchdone", queue.clone(), |p: Value, ctx: &Ctx| {
            let batch = &p["batch"]; // {id, kind, total, succeeded, failed}
            let status = ctx.get_batch(batch["id"].as_str().unwrap_or(""))?;
            report(ctx, "batchdone", &p, json!({"kind": batch["kind"], "total": batch["total"], "succeeded": batch["succeeded"],
                "failed": batch["failed"], "status": status.status}))
        }),
        // #endregion batch
        // #region client-reads
        JobDef::new("conf.wfclient", queue.clone(), |p: Value, ctx: &Ctx| {
            let wf = p["wf_id"].as_str().unwrap_or("").to_string();
            let doubled = ctx.query_workflow(&wf, "doubled")?;
            let run = ctx.describe_workflow(&wf)?;
            let events = ctx.workflow_history(&wf, 0, 200)?;
            let mut set = joobq::Map::new();
            set.insert("conf_tag".into(), p["probe"].clone());
            let changed = ctx.upsert_workflow_attributes(&wf, Some(set), None)?;
            ctx.signal_workflow(&wf, "release", json!({"by": p["probe"]}))?;
            let result = ctx.workflow_result(&wf, 20_000)?;
            report(ctx, "wfclient", &p, json!({
                "doubled": doubled, "status": run["status"], "closed": run["closed"], "events": events.len(),
                "tag": changed["attributes"]["conf_tag"], "result_status": result["status"], "result_closed": result["closed"],
            }))
        }),
        // #endregion client-reads
        // #region wf-update-client
        JobDef::new("conf.wfupdate", queue.clone(), |p: Value, ctx: &Ctx| {
            let wf = p["wf_id"].as_str().unwrap_or("").to_string();
            let outcome = ctx.update_workflow(&wf, "echo", json!({"v": p["probe"]}), None, Some(10_000))?;
            report(ctx, "wfupdate", &p, json!({"status": outcome["status"], "got": outcome["result"]["got"]}))
        }),
        // #endregion wf-update-client
        JobDef::new("conf.mw", queue.clone(), |_p: Value, ctx: &Ctx| {
            ctx.app.trace(&ctx.task.id, "handler");
            Ok(json!({"x": 1}))
        }),
        JobDef::new("conf.mw_skip", queue.clone(), |p: Value, ctx: &Ctx| {
            report(ctx, "mw_skip_ran", &p, json!({}))?; // must never run: m2 does not call next
            Ok(json!({"ran": true}))
        }),
        JobDef::new("conf.slow", queue.clone(), |p: Value, ctx: &Ctx| {
            std::thread::sleep(std::time::Duration::from_millis(p["ms"].as_u64().unwrap_or(2500)));
            report(ctx, "slow", &p, json!({}))
        }),
    ];

    fn ok(_i: Value, _c: &Ctx) -> joobq::Result<Value> {
        Ok(json!({"ok": true}))
    }
    fn branch(_i: Value, _c: &Ctx) -> joobq::Result<Value> {
        let start = now_ms();
        std::thread::sleep(std::time::Duration::from_millis(1500));
        Ok(json!({"start_ms": start, "end_ms": now_ms()}))
    }
    fn timed(_i: Value, _c: &Ctx) -> joobq::Result<Value> {
        let start = now_ms();
        std::thread::sleep(std::time::Duration::from_millis(300));
        Ok(json!({"start_ms": start, "end_ms": now_ms()}))
    }
    // #region wf-non-retryable-error
    fn declined(_i: Value, _c: &Ctx) -> joobq::Result<Value> {
        // Its class is the error type the `nonretry` workflow lists as non-retryable (a retryable error otherwise).
        Err(Error::new("card declined").with_class("CardDeclined"))
    }
    // #endregion wf-non-retryable-error
    // #region wf-heartbeat-activity
    fn beating(_i: Value, ctx: &Ctx) -> joobq::Result<Value> {
        // Attempt 1 never beats and is timed out by heartbeat_ms; attempt 2 beats and finishes.
        if ctx.attempt() == 1 {
            std::thread::sleep(std::time::Duration::from_secs(6));
            return Ok(json!({"attempt": 1}));
        }
        for _ in 0..10 {
            ctx.heartbeat()?;
            std::thread::sleep(std::time::Duration::from_millis(200));
        }
        Ok(json!({"attempt": ctx.attempt()}))
    }
    // #endregion wf-heartbeat-activity
    fn sleepy(_i: Value, _c: &Ctx) -> joobq::Result<Value> {
        std::thread::sleep(std::time::Duration::from_secs(4));
        Ok(json!({"ok": true}))
    }
    fn check(_i: Value, _c: &Ctx) -> joobq::Result<Value> {
        Ok(json!({"go": false, "yes": true}))
    }
    fn pre(_i: Value, _c: &Ctx) -> joobq::Result<Value> {
        Ok(json!({"x": 5}))
    }
    fn count(i: Value, _c: &Ctx) -> joobq::Result<Value> {
        let n = i["n"].as_i64().unwrap_or(0) + 1;
        Ok(json!({"n": n, "more": n < 3}))
    }
    fn release_hold(i: Value, _c: &Ctx) -> joobq::Result<Value> {
        Ok(json!({"released_hold": i}))
    }
    fn charge(_i: Value, _c: &Ctx) -> joobq::Result<Value> {
        Err(Error::non_retryable("card declined"))
    }
    // #region wf-scope-activity
    fn long_step(_i: Value, ctx: &Ctx) -> joobq::Result<Value> {
        // Runs until its scope is cancelled: ctx.heartbeat() answers true once a cancel was asked for.
        for _ in 0..150 {
            if ctx.heartbeat()? {
                return Ok(json!({"stopped": true}));
            }
            std::thread::sleep(std::time::Duration::from_millis(200));
        }
        Ok(json!({"stopped": false}))
    }
    // #endregion wf-scope-activity
    // #region wf-update-handler
    fn rename(i: Value, _c: &Ctx) -> joobq::Result<Value> {
        Ok(json!({"renamed": i["name"]}))
    }
    // #endregion wf-update-handler
    let wf = |kind: &str| Workflow::<App>::new(format!("conf-{}-{}", kind, lang)).task_queue(wf_queue.clone());
    let workflows = vec![
        // #region wf-steps
        wf("steps")
            .step_with("a", |i: Value, ctx: &Ctx| Ok(json!({"doubled": i["x"].as_i64().unwrap_or(0) * 2, "marker": ctx.app.marker, "tenant": ctx.context.get("tenant_id")})),
                StepOptions { input: json!({"x": input(Some("x"))}), ..Default::default() })
            .step_with("b", |i: Value, _ctx: &Ctx| Ok(json!({"plus_one": i["v"].as_i64().unwrap_or(0) + 1})),
                StepOptions { input: json!({"v": output("a", Some("doubled"))}), ..Default::default() }),
        // #endregion wf-steps
        // #region wf-retry
        wf("retry").step_with("flaky", |_i: Value, ctx: &Ctx| {
            let calls = ctx.attempt(); // the engine retries the step: its attempt number counts the calls
            if calls < 3 {
                return Err(Error::new(format!("flaky call {}", calls)));
            }
            Ok(json!({"calls": calls}))
        }, StepOptions { retry: Some(retry_policy(3, 100, 2.0, 1000)), ..Default::default() }),
        // #endregion wf-retry
        // #region wf-saga
        wf("saga")
            .step_with("reserve", |i: Value, _ctx: &Ctx| Ok(json!({"reservation": format!("res-{}", i["probe"].as_str().unwrap_or(""))})), StepOptions {
                input: json!({"probe": input(Some("probe"))}),
                compensate: Some(Compensation::new(|i: Value, _ctx: &Ctx| Ok(json!({"released": i})), Some(output("reserve", Some("reservation"))))),
                ..Default::default()
            })
            .step("charge", |_i: Value, _ctx: &Ctx| Err(Error::non_retryable("card declined"))),
        // #endregion wf-saga
        // #region wf-parallel
        wf("parallel")
            .parallel(|b| b.step("p1", |_i: Value, _c: &Ctx| Ok(json!({"v": 1}))).step("p2", |_i: Value, _c: &Ctx| Ok(json!({"v": 2}))))
            .step_with("join", |i: Value, _ctx: &Ctx| Ok(json!({"sum": i["a"].as_i64().unwrap_or(0) + i["b"].as_i64().unwrap_or(0)})),
                StepOptions { input: json!({"a": output("p1", Some("v")), "b": output("p2", Some("v"))}), ..Default::default() }),
        // #endregion wf-parallel
        // #region wf-signal
        wf("signal")
            .step("before", |_i: Value, _c: &Ctx| Ok(json!({"ok": true})))
            .wait_for("approval", "approve", 60_000)
            .step_with("after", |i: Value, _c: &Ctx| Ok(json!({"approved_by": i["by"]})), StepOptions { input: json!({"by": output("approval", Some("by"))}), ..Default::default() }),
        // #endregion wf-signal
        // #region wf-timer
        wf("timer").timer("pause", 3000).step("after", |_i: Value, _c: &Ctx| Ok(json!({"now_ms": now_ms()}))),
        // #endregion wf-timer
        wf("resume")
            .step("first", |_i: Value, ctx: &Ctx| Ok(json!({"attempt": ctx.attempt(), "pid": std::process::id()})))
            .step_with("slow", |_i: Value, ctx: &Ctx| {
                if ctx.attempt() == 1 {
                    std::thread::sleep(std::time::Duration::from_secs(60));
                }
                Ok(json!({"attempt": ctx.attempt()}))
            }, StepOptions { retry: Some(retry_policy(3, 100, 2.0, 30_000)), ..Default::default() }),
        wf("overlap").parallel(|b| b.step("s1", branch).step("s2", branch)),
        // #region wf-query
        wf("query")
            .step_with("a", |i: Value, _c: &Ctx| Ok(json!({"doubled": i["x"].as_i64().unwrap_or(0) * 2})),
                StepOptions { input: json!({"x": input(Some("x"))}), ..Default::default() })
            .wait_for("hold", "release", 60_000)
            .step("b", ok)
            .query("doubled", output("a", Some("doubled")))
            .query("who", input(Some("who")))
            .query("released_by", output("hold", Some("by"))),
        // #endregion wf-query
        wf("blueprint")
            .step_with("first", ok, StepOptions { retry: Some(retry_policy(2, 100, 2.0, 1000)), ..Default::default() })
            .parallel(|b| b.step("left", ok).step("right", ok))
            .wait_for("gate", "go", 60_000)
            .step("last", ok),
        // #region wf-after
        wf("after").parallel(|b| b.step("a1", timed).step_with("a2", timed, StepOptions { after: vec!["a1".into()], ..Default::default() })),
        // #endregion wf-after
        // #region wf-non-retryable
        wf("nonretry").step_with("decline", declined,
            StepOptions { retry: Some(retry_policy(5, 10, 2.0, 30_000).non_retryable(["CardDeclined"])), ..Default::default() }),
        // #endregion wf-non-retryable
        // #region wf-heartbeat
        wf("heartbeat").step_with("beat", beating,
            StepOptions { heartbeat_ms: Some(2500), retry: Some(retry_policy(2, 10, 2.0, 30_000)), ..Default::default() }),
        // #endregion wf-heartbeat
        // #region wf-timeout
        wf("deadline").timeout_ms(1500).step("slow", sleepy),
        // #endregion wf-timeout
        // #region wf-only-if
        wf("cond")
            .step("check", check)
            .step_with("skipped", ok, StepOptions { only_if: Some(output("check", Some("go"))), ..Default::default() })
            .step_with("ran", ok, StepOptions { only_if: Some(output("check", Some("yes"))), ..Default::default() }),
        // #endregion wf-only-if
        // #region wf-child
        wf("parent")
            .step("pre", pre)
            .child_with("kid", format!("conf-steps-{}", lang), ChildOptions { input: Some(json!({"x": output("pre", Some("x"))})), ..Default::default() }),
        // #endregion wf-child
        // #region wf-continue-as-new
        wf("loop")
            .step_with("count", count, StepOptions { input: json!({"n": input(Some("n"))}), ..Default::default() })
            .continue_as_new(ContinueAsNew {
                input: Some(json!({"n": output("count", Some("n"))})),
                only_if: Some(output("count", Some("more"))),
                ..Default::default()
            }),
        // #endregion wf-continue-as-new
        // #region wf-wait-compensation
        wf("waitsaga")
            .timer_with("hold", 300, WaitOptions { compensate: Some(Compensation::new(release_hold, Some(output("hold", None)))), ..Default::default() })
            .step("charge", charge),
        // #endregion wf-wait-compensation
        // #region wf-scope
        wf("scoped")
            .scope("optional", |s| s.step_with("long", long_step, StepOptions { heartbeat_ms: Some(5000), ..Default::default() }))
            .step("after", ok),
        wf("shield")
            .step("charge", charge)
            .scope_with("cleanup", ScopeOptions { non_cancellable: true, ..Default::default() }, |s| s.step("tidy", ok)),
        // #endregion wf-scope
        // #region wf-update
        wf("upd")
            .wait_for("hold", "go", 60_000)
            .update("rename", UpdateOptions { validate: Some(update_input(Some("name"))), message: Some("name is required".into()), ..UpdateOptions::handler(rename) })
            .update("echo", UpdateOptions { result: Some(json!({"got": update_input(None)})), ..Default::default() }),
        // #endregion wf-update
        // #region wf-change-gate
        wf("gated")
            .change("fmt", 0, 2)
            .step_with("old_way", ok, StepOptions { gate: Some(gate("fmt", None, Some(1))), ..Default::default() })
            .step_with("new_way", ok, StepOptions { gate: Some(gate("fmt", Some(2), None)), ..Default::default() }),
        // #endregion wf-change-gate
    ];

    // #region worker
    let mut client = JoobQClient::new(var("JOOBQ_GATEWAY_URL"), var("JOOBQ_SDK_TOKEN"));
    client.service_name = Some(format!("conformance-{}", lang));
    let mut worker = Worker::new(client, var("CONF_WORKER_ID"), vec![queue.clone(), wf_queue.clone()],
        App { marker: var("CONF_APP_MARKER"), calls: Mutex::new(HashMap::new()), traces: Mutex::new(HashMap::new()) });
    worker.concurrency = 8;
    worker.lease_ttl_ms = var("CONF_LEASE_TTL_MS").parse().unwrap_or(30_000);
    for j in jobs {
        worker = worker.register_job(j);
    }
    for w in workflows {
        worker = worker.register_workflow(w);
    }
    worker = worker.use_middleware(m1).use_middleware(m2); // first added = outermost
    if let Err(e) = worker.run() {
        eprintln!("{}", e);
    }
    // #endregion worker
}
