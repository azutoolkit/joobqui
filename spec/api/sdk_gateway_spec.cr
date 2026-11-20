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
      "/api/v1/sdk/batches",
      "/api/v1/sdk/batches/{id}",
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
      "/api/v1/sdk/workflows/{id}/updates",
    ])
    paths.any? { |p| p.includes?("pause") || p.includes?("redrive") || p.includes?("cancel") || p.includes?("terminate") }.should be_false
  end

  it "documents the optional X-JoobQ-SDK header and the 426 sdk_too_old answer on every SDK call but its own document" do
    doc = ApiSpec.get("/api/v1/sdk/openapi.json", headers: {} of String => String, on: AccessSpec.api).json
    doc["paths"].as_h.each do |path, item|
      item.as_h.each_value do |operation|
        header = operation["parameters"]?.try(&.as_a.find { |p| p["in"] == "header" && p["name"] == "X-JoobQ-SDK" })
        if path == "/api/v1/sdk/openapi.json"
          {header, operation["responses"]["426"]?}.should eq({nil, nil})
        else
          header.not_nil!["required"].as_bool.should be_false
          operation["responses"]["426"]["$ref"].should eq("#/components/responses/SdkTooOld")
        end
      end
    end
    doc["components"]["responses"]["SdkTooOld"]["content"]["application/json"]["schema"]["properties"]["error"]["properties"]["details"]?.should_not be_nil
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

  it "records a worker that sends no sdk_version as unknown, not as a version it never reported" do
    body = {worker_id: "silent-worker", sdk_language: "go", task_queues: ["default"]}
    ApiSpec.post("/api/v1/sdk/workers/register", body, headers: headers, on: AccessSpec.api).status.should eq(200)

    workers = ApiSpec.get("/api/v1/workers", headers: headers, on: AccessSpec.api).json["items"].as_a
    workers.find { |w| w["id"].as_s == "silent-worker" }.not_nil!["sdk_version"].as_s.should eq("")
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
    raw_in_redis = JoobQ::RedisStore.instance.redis.lindex(JoobQ::Keys.queue("default"), 0).not_nil!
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
      latest.steps.map(&.id).should eq(["reserve", "charge", "notify", "approval", "cool_off", "receipt"])
      latest.task_queue.should eq("checkout-py")
      latest.queries.has_key?("receipt").should be_true

      # Another structure with the same queries is another version, with a definition of its own.
      extra = blueprint.call(true).as_h.dup
      extra["nodes"] = JSON::Any.new(extra["nodes"].as_a + [JSON.parse(%({"name": "archive", "kind": "step"}))])
      third = register.call(JSON::Any.new(extra))
      third.json["created"].as_bool.should be_true
      third.json["definition"].as_s.should_not eq(changed.json["definition"].as_s)
    end

    it "shows an SDK run with its blueprint's structure and answers its queries from the steps' outputs" do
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
      by_id["charge"]["activity"].as_s.should eq("BlueprintCheckout/charge")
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

      take = ->(step : String) do
        WfSpec.decide # an orchestrator pass sends the next steps to the task queue
        tasks = ApiSpec.post("/api/v1/sdk/tasks/poll", {worker_id: "py-1", task_queues: ["checkout-py"], max_tasks: 5},
          headers: headers, on: AccessSpec.api).json["tasks"].as_a
        tasks.find { |t| t["step_id"].as_s == step }.not_nil!
      end
      finish = ->(task : JSON::Any, output : JSON::Any) do
        ApiSpec.post("/api/v1/sdk/tasks/#{task["lease_token"].as_s}/complete", {worker_id: "py-1", output: output},
          headers: headers, on: AccessSpec.api).json["status"].as_s.should eq("completed")
      end
      finish.call(take.call("reserve"), JSON.parse(%({"held": true})))
      finish.call(take.call("charge"), JSON.parse(%({"amount": 4999})))
      query.call("total").json["result"].as_i.should eq(4999)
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
      bad.call(ok, {"x" => "${steps.a.output.total}"}).status.should eq(200)

      WfSpec.register(JoobQPro::Workflows::Definition.new("NativeOnly", [JoobQPro::Workflows::Step.activity("a", "act")]))
      ApiSpec.post("/api/v1/sdk/blueprints", {name: "NativeOnly", sdk_language: "go", blueprint: {nodes: ok}},
        headers: headers, on: AccessSpec.api).status.should eq(409)
    end
  end

  it "refuses push delivery: workers long-poll, and no callback is ever stored" do
    reply = ApiSpec.post("/api/v1/sdk/workers/register", {
      worker_id: "push-worker", sdk_language: "python", sdk_version: "1.0.0", task_queues: ["default"],
      delivery_mode: "push", callback_url: "http://127.0.0.1:9/joobq",
    }, headers: headers, on: AccessSpec.api)
    reply.status.should eq(422)
    reply.body.should contain("push delivery is not supported")
    ApiSpec.store.redis.exists("joobqui:sdk:callbacks").should eq(0)
    ApiSpec.get("/api/v1/workers", headers: headers, on: AccessSpec.api).json["items"].as_a
      .any? { |w| w["id"].as_s == "push-worker" }.should be_false
  end
end

describe "JoobQUI::Api::Resources::SdkGateway::SUPPORTED_LANGUAGES" do
  it "names every SDK language a worker may register as, Elixir included" do
    JoobQUI::Api::Resources::SdkGateway::SUPPORTED_LANGUAGES.should contain("elixir")
  end
end
