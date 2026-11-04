require "./workflow_support"

describe JoobQUI::Api::Resources::SdkGateway do
  headers = {"Authorization" => "Bearer #{ApiSpec::TOKEN}"}

  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    AccessSpec.reset
  end

  it "serves a dedicated OpenAPI 3.1 document for /api/v1/sdk/* with zero management routes" do
    reply = ApiSpec.get("/api/v1/sdk/openapi.json", headers: {} of String => String, on: AccessSpec.api)
    reply.status.should eq(200)
    doc = reply.json
    doc["openapi"].as_s.should eq("3.1.0")
    paths = doc["paths"].as_h.keys.sort!
    paths.should eq([
      "/api/v1/sdk/jobs",
      "/api/v1/sdk/openapi.json",
      "/api/v1/sdk/tasks/poll",
      "/api/v1/sdk/tasks/{token}/complete",
      "/api/v1/sdk/tasks/{token}/fail",
      "/api/v1/sdk/tasks/{token}/heartbeat",
      "/api/v1/sdk/workers/register",
      "/api/v1/sdk/workers/{id}/deregister",
      "/api/v1/sdk/workflows",
      "/api/v1/sdk/workflows/{id}/signal",
    ])
    paths.any? { |p| p.includes?("pause") || p.includes?("redrive") || p.includes?("cancel") || p.includes?("terminate") }.should be_false
  end

  it "registers and deregisters polyglot workers with language, version, active leases, and poll latency" do
    reg = ApiSpec.post("/api/v1/sdk/workers/register", {
      worker_id:       "py-worker-1",
      sdk_language:    "Python",
      sdk_version:     "1.2.0",
      service_name:    "billing-worker",
      host:            "ip-10-0-1-12",
      pid:             4242,
      task_queues:     ["payments", "default"],
      concurrency:     8,
      active_leases:   3,
      poll_latency_ms: 4.5,
      delivery_mode:   "poll",
    }, headers: headers, on: AccessSpec.api)
    reg.status.should eq(200)
    reg.json["worker_id"].as_s.should eq("py-worker-1")

    workers = ApiSpec.get("/api/v1/workers", headers: headers, on: AccessSpec.api).json["items"].as_a
    py = workers.find { |w| w["id"].as_s == "py-worker-1" }.not_nil!
    py["sdk_language"].as_s.should eq("python")
    py["sdk_version"].as_s.should eq("1.2.0")
    py["service_name"].as_s.should eq("billing-worker")
    py["active_leases"].as_i.should eq(3)
    py["poll_latency_ms"].as_f.should eq(4.5)

    dereg = ApiSpec.post("/api/v1/sdk/workers/py-worker-1/deregister", nil, headers: headers, on: AccessSpec.api)
    dereg.status.should eq(200)
    dereg.json["status"].as_s.should eq("stopped")
  end

  it "enqueues encrypted and deduplicated jobs, respects queue pause & concurrency, and moves failed jobs to DLQ" do
    key_b64 = Base64.strict_encode(Bytes.new(32, 9_u8))
    JoobQ.config.payload_keys = JoobQ::Encryption::Keys.parse("k1:#{key_b64}", "JOOBQUI_PAYLOAD_KEYS")

    enq = ApiSpec.post("/api/v1/sdk/jobs", {
      queue:          "default",
      job_type:       "SendInvoiceJob",
      payload:        {customer_id: "cust_1", ssn: "123-45-6789"},
      context:        {tenant_id: "acme-corp", user_id: "usr_42", locale: "en-US", traceparent: "00-4bf92f3577b34da6a3ce929d0e0e4736-00f067aa0ba902b7-01"},
      encrypt_fields: ["ssn"],
      max_retries:    0,
      unique_key:     "invoice:cust_1",
    }, headers: headers, on: AccessSpec.api)
    enq.status.should eq(201)
    jid = enq.json["jid"].as_s
    enq.json["status"].as_s.should eq("enqueued")

    # Duplicate unique_key returns deduplicated with the same jid
    dup = ApiSpec.post("/api/v1/sdk/jobs", {
      queue:      "default",
      job_type:   "SendInvoiceJob",
      payload:    {customer_id: "cust_1"},
      unique_key: "invoice:cust_1",
    }, headers: headers, on: AccessSpec.api)
    dup.status.should eq(201)
    dup.json["status"].as_s.should eq("deduplicated")
    dup.json["jid"].as_s.should eq(jid)

    # Verify ssn is encrypted at rest in Redis
    raw_in_redis = JoobQ::RedisStore.instance.redis.lindex("default", 0).not_nil!
    raw_in_redis.should_not contain("123-45-6789")

    # Operator pauses queue in /ui/: SDK worker poll must return 0 tasks!
    ApiSpec.post("/api/v1/queues/default/pause", nil, headers: headers, on: AccessSpec.api).status.should eq(204)
    paused_poll = ApiSpec.post("/api/v1/sdk/tasks/poll", {
      worker_id:   "go-worker-1",
      task_queues: ["default"],
      max_tasks:   1,
    }, headers: headers, on: AccessSpec.api)
    paused_poll.status.should eq(200)
    paused_poll.json["tasks"].as_a.should be_empty

    # Operator resumes queue in /ui/: SDK worker poll claims the task, decrypts ssn, and restores request context!
    ApiSpec.post("/api/v1/queues/default/resume", nil, headers: headers, on: AccessSpec.api).status.should eq(204)
    poll = ApiSpec.post("/api/v1/sdk/tasks/poll", {
      worker_id:   "go-worker-1",
      task_queues: ["default"],
      max_tasks:   1,
    }, headers: headers, on: AccessSpec.api)
    poll.status.should eq(200)
    tasks = poll.json["tasks"].as_a
    tasks.size.should eq(1)
    task = tasks[0]
    task["id"].as_s.should eq(jid)
    task["payload"]["ssn"].as_s.should eq("123-45-6789")
    task["context"]["tenant_id"].as_s.should eq("acme-corp")
    task["context"]["user_id"].as_s.should eq("usr_42")
    task["context"]["locale"].as_s.should eq("en-US")
    token = task["lease_token"].as_s

    # Fail task non-retryably -> moves to DeadLetterQueue so operator can redrive from /ui/dlq
    fail_res = ApiSpec.post("/api/v1/sdk/tasks/#{token}/fail", {
      worker_id:     "go-worker-1",
      error_class:   "PaymentGatewayError",
      error_message: "card declined",
      retryable:     false,
      sdk_language:  "go",
      stack_frames:  [{file: "billing/charge.go", line: 88, function: "ChargeCustomer"}],
    }, headers: headers, on: AccessSpec.api)
    fail_res.status.should eq(200)
    fail_res.json["status"].as_s.should eq("dead")

    dlq = ApiSpec.get("/api/v1/dlq", headers: headers, on: AccessSpec.api).json["items"].as_a
    dlq.any? { |d| d["jid"].as_s == jid }.should be_true
  end

  it "executes polyglot workflows with step checkpoints, heartbeats, and structured cross-language stack traces" do
    start_res = ApiSpec.post("/api/v1/sdk/workflows", {
      name:       "OrderFulfillment",
      id:         "wf-polyglot-1",
      task_queue: "default",
      input:      {order_id: "ord_99"},
      context:    {tenant_id: "acme-corp", request_id: "req_abc"},
    }, headers: headers, on: AccessSpec.api)
    start_res.status.should eq(201)
    start_res.json["id"].as_s.should eq("wf-polyglot-1")

    sig_res = ApiSpec.post("/api/v1/sdk/workflows/wf-polyglot-1/signal", {
      name:    "payment_approved",
      payload: {tx_id: "tx_123"},
    }, headers: headers, on: AccessSpec.api)
    sig_res.status.should eq(200)
    sig_res.json["accepted"].as_bool.should be_true

    poll = ApiSpec.post("/api/v1/sdk/tasks/poll", {
      worker_id:   "ts-worker-1",
      task_queues: ["default"],
      max_tasks:   1,
    }, headers: headers, on: AccessSpec.api)
    task = poll.json["tasks"].as_a.first
    task["kind"].as_s.should eq("workflow")
    task["workflow_id"].as_s.should eq("wf-polyglot-1")
    task["context"]["tenant_id"].as_s.should eq("acme-corp")
    task["context"]["request_id"].as_s.should eq("req_abc")
    token = task["lease_token"].as_s

    hb = ApiSpec.post("/api/v1/sdk/tasks/#{token}/heartbeat", {
      worker_id:    "ts-worker-1",
      lease_ttl_ms: 30_000,
    }, headers: headers, on: AccessSpec.api)
    hb.status.should eq(200)
    hb.json["cancel_requested"].as_bool.should be_false

    # Fail workflow with checkpoints and TypeScript stack frames
    fail_wf = ApiSpec.post("/api/v1/sdk/tasks/#{token}/fail", {
      worker_id:      "ts-worker-1",
      error_class:    "InventoryShortfallError",
      error_message:  "SKU-42 out of stock",
      retryable:      false,
      sdk_language:   "typescript",
      stack_frames:   [{file: "src/workflows/order.ts", line: 54, function: "reserveInventory"}],
      raw_stacktrace: "InventoryShortfallError: SKU-42 out of stock\n    at reserveInventory (src/workflows/order.ts:54:11)",
      checkpoints:    {"charge_card" => {charged: true, amount: 4999}},
    }, headers: headers, on: AccessSpec.api)
    fail_wf.status.should eq(200)

    # Console /ui/workflows/:id shows the completed checkpoint step AND the polyglot failure stack frames!
    detail = ApiSpec.get("/api/v1/workflows/wf-polyglot-1", headers: headers, on: AccessSpec.api).json
    detail["status"].as_s.should eq("failed")
    detail["failure"]["type"].as_s.should eq("InventoryShortfallError")
    detail["failure"]["sdk_language"].as_s.should eq("typescript")
    detail["failure"]["stack_frames"][0]["file"].as_s.should eq("src/workflows/order.ts")
    detail["failure"]["stack_frames"][0]["line"].as_i.should eq(54)
    steps = detail["steps"].as_a
    steps.any? { |s| s["id"].as_s == "charge_card" && s["status"].as_s == "completed" }.should be_true
  end

  it "never hands a code-first SDK workflow to the Crystal activity workers on wf_activities" do
    start = ApiSpec.post("/api/v1/sdk/workflows", {
      name:       "CustomerOnboardingWorkflow",
      id:         "wf-ruby-onboarding-1",
      task_queue: "crm-ruby",
      input:      {tenant_id: "acme-enterprise", plan: "enterprise"},
    }, headers: headers, on: AccessSpec.api)
    start.status.should eq(201)

    WfSpec.decide # an orchestrator pass, as the --demo-worker process makes
    redis = ApiSpec.store.redis
    redis.llen(JoobQPro::Workflows::QUEUE).should eq(0)
    state, _ = WfSpec.engine.load("wf-ruby-onboarding-1").not_nil!
    state.closed?.should be_false
    state.step("execute").status.waiting?.should be_true
    redis.llen("crm-ruby").should eq(1)

    task = ApiSpec.post("/api/v1/sdk/tasks/poll", {
      worker_id:   "rb-crm-1",
      task_queues: ["crm-ruby"],
      max_tasks:   1,
    }, headers: headers, on: AccessSpec.api).json["tasks"].as_a.first
    task["kind"].as_s.should eq("workflow")
    # The reserved signal would close the run while the SDK worker still runs it, from either API.
    ApiSpec.post("/api/v1/sdk/workflows/wf-ruby-onboarding-1/signal", {name: "joobqui.sdk.execute"},
      headers: headers, on: AccessSpec.api).status.should eq(422)
    ApiSpec.post("/api/v1/workflows/wf-ruby-onboarding-1/signal", {name: "joobqui.sdk.execute"},
      headers: headers, on: AccessSpec.api).status.should eq(422)
    WfSpec.engine.load("wf-ruby-onboarding-1").not_nil![0].closed?.should be_false

    done = ApiSpec.post("/api/v1/sdk/tasks/#{task["lease_token"].as_s}/complete", {
      worker_id:   "rb-crm-1",
      output:      {onboarded: true},
      checkpoints: {"provision-tenant" => {ok: true}, "execute" => {shadowed: true}},
    }, headers: headers, on: AccessSpec.api)
    done.status.should eq(200)
    ApiSpec.store.redis.llen(JoobQPro::Workflows::QUEUE).should eq(0)

    WfSpec.decide
    detail = ApiSpec.get("/api/v1/workflows/wf-ruby-onboarding-1", headers: headers, on: AccessSpec.api).json
    detail["status"].as_s.should eq("completed")
    detail["steps"].as_a.any? { |s| s["id"].as_s == "provision-tenant" && s["status"].as_s == "completed" }.should be_true
  end

  it "replaces a stand-in definition registered as an activity by an earlier version" do
    legacy = JoobQPro::Workflows::Definition.new("TreasuryReconciliationWorkflow",
      [JoobQPro::Workflows::Step.activity("execute", "TreasuryReconciliationWorkflow")])
    WfSpec.register(legacy)

    ApiSpec.post("/api/v1/sdk/workflows", {
      name: "TreasuryReconciliationWorkflow", id: "wf-rust-treasury-1", task_queue: "ledger-rust", input: {batch_id: "b1"},
    }, headers: headers, on: AccessSpec.api).status.should eq(201)

    WfSpec.decide
    ApiSpec.store.redis.llen(JoobQPro::Workflows::QUEUE).should eq(0)
    latest = WfSpec.engine.latest_definition("TreasuryReconciliationWorkflow").not_nil!
    latest.version.should eq(2)
    latest.steps[0].kind.signal?.should be_true
  end

  it "signs and verifies X-JoobQ-Signature for in-app push webhook task delivery" do
    body = %({"lease_token":"tok_1","kind":"job","id":"j_1","queue":"default","name":"SendEmail","context":{"tenant_id":"acme"}})
    now = 1_700_000_000_000_i64
    sig = JoobQUI::Api::Resources::SdkGateway.sign_push_payload(body, now, "sdk-secret-token")
    sig.should start_with("t=1700000000000,v1=")

    JoobQUI::Api::Resources::SdkGateway.verify_push_signature(body, sig, "sdk-secret-token", now_ms: now + 5_000).should be_true
    JoobQUI::Api::Resources::SdkGateway.verify_push_signature(body, sig, "wrong-token", now_ms: now + 5_000).should be_false
    JoobQUI::Api::Resources::SdkGateway.verify_push_signature(body, sig, "sdk-secret-token", now_ms: now + 600_000).should be_false
  end
end
