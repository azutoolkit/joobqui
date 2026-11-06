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
      "/api/v1/sdk/blueprints",
      "/api/v1/sdk/jobs",
      "/api/v1/sdk/jobs/batch",
      "/api/v1/sdk/openapi.json",
      "/api/v1/sdk/rate-limit",
      "/api/v1/sdk/schedules",
      "/api/v1/sdk/tasks/ack",
      "/api/v1/sdk/tasks/heartbeat",
      "/api/v1/sdk/tasks/poll",
      "/api/v1/sdk/tasks/{token}/complete",
      "/api/v1/sdk/tasks/{token}/fail",
      "/api/v1/sdk/tasks/{token}/heartbeat",
      "/api/v1/sdk/workers/register",
      "/api/v1/sdk/workers/{id}/deregister",
      "/api/v1/sdk/workflows",
      "/api/v1/sdk/workflows/{id}",
      "/api/v1/sdk/workflows/{id}/history",
      "/api/v1/sdk/workflows/{id}/query",
      "/api/v1/sdk/workflows/{id}/result",
      "/api/v1/sdk/workflows/{id}/search-attributes",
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

  describe "workflow blueprints" do
    blueprint = ->(extra_query : Bool) do
      queries = {"total" => "${steps.charge.output.amount}", "customer" => "${input.customer}", "approver" => "${steps.approval.output.by}"}
      queries["receipt"] = "${steps.receipt.output}" if extra_query
      JSON.parse({
        name:       "BlueprintCheckout",
        version:    1,
        task_queue: "checkout-py",
        queries:    queries,
        nodes:      [
          {name: "reserve", kind: "step", activity: "reserve_stock", references: ["${input.sku}"],
           compensate: {activity: "release_stock", references: ["${steps.reserve.output}"]}},
          {name: "parallel_2", kind: "parallel", children: [
            {name: "charge", kind: "step", activity: "charge_card", references: ["${input.customer}"],
             retry: {attempts: 3, initial_ms: 100, backoff: 2, maximum_ms: 1000}},
            {name: "notify", kind: "step"},
          ]},
          {name: "approval", kind: "wait_for", signal: "approve", timeout_ms: 60_000},
          {name: "cool_off", kind: "timer", for_ms: 1_000},
          {name: "receipt", kind: "step", references: ["${steps.charge.output}", "${steps.approval.output.by}"]},
        ],
      }.to_json)
    end

    register = ->(body : JSON::Any) do
      ApiSpec.post("/api/v1/sdk/blueprints", {name: body["name"].as_s, sdk_language: "python", worker_id: "py-1", blueprint: body},
        headers: {"Authorization" => "Bearer #{ApiSpec::TOKEN}"}, on: AccessSpec.api)
    end

    it "keeps each new content hash beside the old ones and does nothing for a known one" do
      first = register.call(blueprint.call(false))
      first.status.should eq(200)
      first.json["created"].as_bool.should be_true
      hash = first.json["blueprint_hash"].as_s
      hash.size.should eq(16)

      again = register.call(blueprint.call(false))
      again.json["created"].as_bool.should be_false
      again.json["blueprint_hash"].as_s.should eq(hash)
      again.json["definition"].as_s.should eq(first.json["definition"].as_s)
      WfSpec.engine.latest_definition("BlueprintCheckout").not_nil!.version.should eq(1)

      changed = register.call(blueprint.call(true))
      changed.json["created"].as_bool.should be_true
      changed.json["blueprint_hash"].as_s.should_not eq(hash)
      stored = ApiSpec.store.redis.hkeys("joobqui:sdk:blueprints:BlueprintCheckout").map(&.to_s).sort!
      stored.should eq([hash, changed.json["blueprint_hash"].as_s].sort!)
      latest = WfSpec.engine.latest_definition("BlueprintCheckout").not_nil!
      latest.version.should eq(2)
      latest.steps.map(&.id).should eq(["execute"]) # the engine still only waits: the SDK worker runs the nodes
      latest.queries.has_key?("receipt").should be_true

      # Another structure with the same queries is another version, with a definition of its own.
      extra = blueprint.call(true).as_h.dup
      extra["nodes"] = JSON::Any.new(extra["nodes"].as_a + [JSON.parse(%({"name": "archive", "kind": "step"}))])
      third = register.call(JSON::Any.new(extra))
      third.json["created"].as_bool.should be_true
      third.json["definition"].as_s.should_not eq(changed.json["definition"].as_s)
    end

    it "shows an SDK run with its blueprint's structure and answers its queries from the input and checkpoints" do
      register.call(blueprint.call(false)).status.should eq(200)
      ApiSpec.post("/api/v1/sdk/workflows", {name: "BlueprintCheckout", id: "wf-blueprint-1", task_queue: "checkout-py",
                                             input: {customer: "cust-7", sku: "sku-1", api_token: "do-not-show"}},
        headers: headers, on: AccessSpec.api).status.should eq(201)
      # A newer version registered while the run is in flight does not change the run's structure or queries.
      register.call(blueprint.call(true)).json["created"].as_bool.should be_true

      detail = ApiSpec.get("/api/v1/workflows/wf-blueprint-1", headers: headers, on: AccessSpec.api).json
      steps = detail["steps"].as_a
      steps.map(&.["id"].as_s).should eq(["reserve", "charge", "notify", "approval", "cool_off", "receipt"])
      steps.all? { |s| s["status"].as_s == "pending" }.should be_true
      by_id = steps.to_h { |s| {s["id"].as_s, s} }
      by_id["reserve"]["depends_on"].as_a.should be_empty
      by_id["charge"]["depends_on"].as_a.map(&.as_s).should eq(["reserve"])
      by_id["notify"]["depends_on"].as_a.map(&.as_s).should eq(["reserve"])
      by_id["approval"]["depends_on"].as_a.map(&.as_s).sort!.should eq(["charge", "notify"])
      by_id["receipt"]["depends_on"].as_a.map(&.as_s).should eq(["cool_off"])
      by_id["approval"]["kind"].as_s.should eq("signal")
      by_id["approval"]["signal"].as_s.should eq("approve")
      by_id["cool_off"]["kind"].as_s.should eq("timer")
      by_id["charge"]["activity"].as_s.should eq("charge_card")
      by_id["charge"]["max_attempts"].as_i.should eq(3)
      detail["queries"].as_a.map(&.as_s).should contain("total")
      detail["queries"].as_a.map(&.as_s).should_not contain("receipt")
      detail["steps_total"].as_i.should eq(6)

      query = ->(name : String) do
        ApiSpec.post("/api/v1/workflows/wf-blueprint-1/query", {name: name}, headers: headers, on: AccessSpec.api)
      end
      query.call("customer").json["result"].as_s.should eq("cust-7")
      query.call("total").json["result"].raw.should be_nil # charge has not run yet
      query.call("receipt").status.should eq(404)          # the run keeps the version it started on

      task = ApiSpec.post("/api/v1/sdk/tasks/poll", {worker_id: "py-1", task_queues: ["checkout-py"], max_tasks: 1},
        headers: headers, on: AccessSpec.api).json["tasks"].as_a.first
      token = task["lease_token"].as_s
      ApiSpec.post("/api/v1/sdk/tasks/#{token}/heartbeat", {
        worker_id: "py-1", checkpoints: {"reserve" => {held: true}, "charge" => {amount: 4999}, "notify" => {sent: true}},
      }, headers: headers, on: AccessSpec.api).status.should eq(200)
      ApiSpec.post("/api/v1/sdk/tasks/#{token}/complete", {
        worker_id: "py-1", suspend: {step_id: "approval", kind: "signal", signal: "approve", timeout_ms: 60_000},
      }, headers: headers, on: AccessSpec.api).json["status"].as_s.should eq("waiting")

      query.call("total").json["result"].as_i.should eq(4999)
      detail = ApiSpec.get("/api/v1/workflows/wf-blueprint-1", headers: headers, on: AccessSpec.api).json
      states = detail["steps"].as_a.to_h { |s| {s["id"].as_s, s["status"].as_s} }
      states.should eq({"reserve" => "completed", "charge" => "completed", "notify" => "completed", "approval" => "waiting",
                        "cool_off" => "pending", "receipt" => "pending"})

      ApiSpec.post("/api/v1/workflows/wf-blueprint-1/signal", {name: "approve", payload: {by: "alice"}},
        headers: headers, on: AccessSpec.api).status.should eq(204)
      AccessSpec.api.sdk_gateway.sweep(4_i64)
      query.call("approver").json["result"].as_s.should eq("alice")
      ApiSpec.post("/api/v1/workflows/wf-blueprint-1/query", {name: "state"}, headers: headers, on: AccessSpec.api).status.should eq(200)
    end

    it "refuses a blueprint whose references, queries or nodes the engine could not serve" do
      bad = ->(nodes : Array(Hash(String, JSON::Any)), queries : Hash(String, String)) do
        ApiSpec.post("/api/v1/sdk/blueprints", {name: "BadBlueprint", sdk_language: "go",
                                                blueprint: {nodes: nodes, queries: queries}}, headers: headers, on: AccessSpec.api)
      end
      step = ->(name : String, refs : Array(String)) do
        {"name" => JSON::Any.new(name), "kind" => JSON::Any.new("step"), "references" => JSON::Any.new(refs.map { |r| JSON::Any.new(r) })}
      end
      ok = [step.call("a", ["${input.x}"])]
      bad.call(ok, {"x" => "${steps.missing.output}"}).status.should eq(422)
      bad.call(ok, {"state" => "${input}"}).status.should eq(422)
      bad.call(ok, {"x" => "not a reference"}).status.should eq(422)
      bad.call([step.call("a", ["${steps.ghost.output}"])], {} of String => String).status.should eq(422)
      bad.call([step.call("a", [] of String), step.call("a", [] of String)], {} of String => String).status.should eq(422)
      bad.call([step.call("execute", [] of String)], {} of String => String).status.should eq(422)
      bad.call([{"name" => JSON::Any.new("w"), "kind" => JSON::Any.new("wait_for"), "signal" => JSON::Any.new("joobqui.sdk.execute")}],
        {} of String => String).status.should eq(422)
      bad.call(ok, {"x" => "${steps.a.output.total}"}).status.should eq(200)

      WfSpec.register(JoobQPro::Workflows::Definition.new("NativeOnly", [JoobQPro::Workflows::Step.activity("a", "act")]))
      ApiSpec.post("/api/v1/sdk/blueprints", {name: "NativeOnly", sdk_language: "go", blueprint: {nodes: ok}},
        headers: headers, on: AccessSpec.api).status.should eq(409)
    end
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
