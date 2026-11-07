require "./access_support"

# Wave 3: with `workflow_engine` the joobq-pro engine conducts SDK workflows. A blueprint is compiled into a real
# definition on its task queue; each step reaches the SDK worker as its own task, and the engine retries, compensates
# and closes the run from the outcomes the worker reports.
module EngineSpec
  HEADERS = {"Authorization" => "Bearer #{ApiSpec::TOKEN}"}

  def self.blueprint : NamedTuple
    {name: "eng-flow", version: 1, task_queue: "eng-q", queries: {"doubled" => "${steps.a.output.doubled}"}, nodes: [
      {name: "a", kind: "step", references: ["${input.x}"], compensate: {references: ["${steps.a.output}"]}},
      {name: "b", kind: "step", references: ["${steps.a.output}"], retry: {attempts: 2, initial_ms: 10, backoff: 1.0, maximum_ms: 50}},
    ]}
  end

  # Long-polls `eng-q` until the engine has sent a task (the conductor decides asynchronously).
  def self.take(server : JoobQUI::Api::Server, worker : String = "py-eng-1") : JSON::Any
    deadline = Time.instant + 10.seconds
    loop do
      reply = ApiSpec.post("/api/v1/sdk/tasks/poll", {worker_id: worker, task_queues: ["eng-q"], max_tasks: 1, timeout_ms: 500},
        headers: HEADERS, on: server)
      reply.status.should eq(200)
      if task = reply.json["tasks"].as_a.first?
        return task
      end
      raise "no task arrived on eng-q" if Time.instant > deadline
    end
  end

  def self.complete(server, task : JSON::Any, output, worker = "py-eng-1") : JSON::Any
    reply = ApiSpec.post("/api/v1/sdk/tasks/#{task["lease_token"].as_s}/complete", {worker_id: worker, output: output},
      headers: HEADERS, on: server)
    reply.status.should eq(200)
    reply.json
  end

  def self.fail(server, task : JSON::Any, retryable : Bool, worker = "py-eng-1") : JSON::Any
    reply = ApiSpec.post("/api/v1/sdk/tasks/#{task["lease_token"].as_s}/fail", {worker_id: worker, error_class: "CardDeclined",
                                                                                error_message: "declined", retryable: retryable, sdk_language: "python",
                                                                                stack_frames: [{file: "app.py", line: 7, function: "charge"}]}, headers: HEADERS, on: server)
    reply.status.should eq(200)
    reply.json
  end

  def self.status(server, id : String) : String
    ApiSpec.get("/api/v1/workflows/#{id}", headers: HEADERS, on: server).json["status"].as_s
  end
end

describe "SDK workflows conducted by the engine" do
  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    AccessSpec.reset
  end

  it "hands each step to the SDK worker and lets the engine retry, compensate and close the run" do
    server = AccessSpec.server(workflow_engine: true)
    conductor = server.conductor.not_nil!
    conductor.conductor_only?.should be_true
    conductor.start
    begin
      reg = ApiSpec.post("/api/v1/sdk/blueprints", {name: "eng-flow", sdk_language: "python", blueprint: EngineSpec.blueprint},
        headers: EngineSpec::HEADERS, on: server)
      reg.status.should eq(200)
      definition = ApiSpec.store.redis.get("joobq_pro:wf:def:eng-flow:#{reg.json["definition"].as_s}").not_nil!
      JSON.parse(definition)["task_queue"].as_s.should eq("eng-q")

      ApiSpec.post("/api/v1/sdk/workflows", {name: "eng-flow", id: "eng-1", input: {x: 21}, context: {tenant_id: "t1"}},
        headers: EngineSpec::HEADERS, on: server).status.should eq(201)

      a = EngineSpec.take(server)
      {a["kind"].as_s, a["name"].as_s, a["step_id"].as_s, a["attempt"].as_i}.should eq({"activity", "eng-flow/a", "a", 1})
      a["payload"]["x"].as_i.should eq(21) # the run's input: the SDK resolves the step's references itself
      a["context"]["tenant_id"].as_s.should eq("t1")
      EngineSpec.complete(server, a, {doubled: 42})["status"].as_s.should eq("completed")

      b1 = EngineSpec.take(server)
      {b1["name"].as_s, b1["attempt"].as_i}.should eq({"eng-flow/b", 1})
      b1["checkpoints"]["a"]["doubled"].as_i.should eq(42)
      EngineSpec.fail(server, b1, retryable: true)["status"].as_s.should eq("failed")
      b2 = EngineSpec.take(server) # the engine retried it with the blueprint's policy
      {b2["name"].as_s, b2["attempt"].as_i}.should eq({"eng-flow/b", 2})
      EngineSpec.fail(server, b2, retryable: false)

      undo = EngineSpec.take(server)
      {undo["kind"].as_s, undo["name"].as_s}.should eq({"compensation", "eng-flow/a/compensate"})
      EngineSpec.complete(server, undo, {released: true})

      deadline = Time.instant + 10.seconds
      until EngineSpec.status(server, "eng-1") == "failed"
        raise "the run did not fail" if Time.instant > deadline
        sleep 50.milliseconds
      end
      detail = ApiSpec.get("/api/v1/workflows/eng-1", headers: EngineSpec::HEADERS, on: server).json
      detail["failure"]["message"].as_s.should eq("declined")
      ApiSpec.post("/api/v1/workflows/eng-1/query", {name: "doubled"}, headers: EngineSpec::HEADERS, on: server)
        .json["result"].as_i.should eq(42)
    ensure
      conductor.stop
    end
  end

  it "fails a step whose worker's lease expired, so its retry policy runs it again" do
    server = AccessSpec.server(workflow_engine: true)
    conductor = server.conductor.not_nil!
    conductor.start
    begin
      ApiSpec.post("/api/v1/sdk/blueprints", {name: "eng-flow", sdk_language: "python", blueprint: EngineSpec.blueprint},
        headers: EngineSpec::HEADERS, on: server).status.should eq(200)
      ApiSpec.post("/api/v1/sdk/workflows", {name: "eng-flow", id: "eng-2", input: {x: 1}}, headers: EngineSpec::HEADERS, on: server)
      a = EngineSpec.take(server)
      EngineSpec.complete(server, a, {doubled: 2})
      b1 = EngineSpec.take(server)
      server.sdk_gateway.reap_expired_leases(Time.utc.to_unix_ms + 3_600_000) # the worker died holding it
      b2 = EngineSpec.take(server)
      {b2["name"].as_s, b2["attempt"].as_i}.should eq({"eng-flow/b", 2})
      reply = ApiSpec.post("/api/v1/sdk/tasks/#{b1["lease_token"].as_s}/complete", {worker_id: "py-eng-1", output: 1},
        headers: EngineSpec::HEADERS, on: server)
      reply.status.should eq(404) # the dead worker's lease is gone
    ensure
      conductor.stop
    end
  end

  it "refuses a suspend from an engine step: the engine runs the waits" do
    server = AccessSpec.server(workflow_engine: true)
    conductor = server.conductor.not_nil!
    conductor.start
    begin
      ApiSpec.post("/api/v1/sdk/blueprints", {name: "eng-flow", sdk_language: "python", blueprint: EngineSpec.blueprint},
        headers: EngineSpec::HEADERS, on: server)
      ApiSpec.post("/api/v1/sdk/workflows", {name: "eng-flow", id: "eng-3", input: {x: 1}}, headers: EngineSpec::HEADERS, on: server)
      a = EngineSpec.take(server)
      ApiSpec.post("/api/v1/sdk/tasks/#{a["lease_token"].as_s}/complete", {worker_id: "py-eng-1", output: nil,
                                                                           suspend: {step_id: "a", kind: "timer", duration_ms: 10}}, headers: EngineSpec::HEADERS, on: server).status.should eq(422)
    ensure
      conductor.stop
    end
  end

  it "runs parallel branches as two step tasks, claimed by one poll and settled by one ack" do
    server = AccessSpec.server(workflow_engine: true)
    conductor = server.conductor.not_nil!
    conductor.start
    begin
      blueprint = {name: "eng-par", version: 1, task_queue: "eng-q", queries: {} of String => String, nodes: [
        {name: "parallel_1", kind: "parallel", children: [
          {name: "s1", kind: "step", references: ["${input}"]},
          {name: "s2", kind: "step", references: ["${input}"]},
        ]},
      ]}
      ApiSpec.post("/api/v1/sdk/blueprints", {name: "eng-par", sdk_language: "python", blueprint: blueprint},
        headers: EngineSpec::HEADERS, on: server).status.should eq(200)
      ApiSpec.post("/api/v1/sdk/workflows", {name: "eng-par", id: "eng-p1", input: {x: 1}}, headers: EngineSpec::HEADERS, on: server)

      tasks = [] of JSON::Any
      deadline = Time.instant + 10.seconds
      while tasks.size < 2
        raise "only #{tasks.size} branch task(s) arrived" if Time.instant > deadline
        reply = ApiSpec.post("/api/v1/sdk/tasks/poll", {worker_id: "py-eng-1", task_queues: ["eng-q"], max_tasks: 4, timeout_ms: 300},
          headers: EngineSpec::HEADERS, on: server)
        tasks.concat(reply.json["tasks"].as_a)
      end
      tasks.map(&.["name"].as_s).sort.should eq(["eng-par/s1", "eng-par/s2"])

      ack = ApiSpec.post("/api/v1/sdk/tasks/ack", {worker_id: "py-eng-1", items: tasks.map { |t|
        {token: t["lease_token"].as_s, outcome: "complete", output: {branch: t["step_id"].as_s}}
      }}, headers: EngineSpec::HEADERS, on: server)
      ack.status.should eq(200)
      ack.json["results"].as_a.map(&.["status"].as_s).should eq(["completed", "completed"])

      deadline = Time.instant + 10.seconds
      until EngineSpec.status(server, "eng-p1") == "completed"
        raise "the run did not complete: #{EngineSpec.status(server, "eng-p1")}" if Time.instant > deadline
        sleep 50.milliseconds
      end
    ensure
      conductor.stop
    end
  end

  it "refuses a blueprint the engine cannot run, and does not leave it registered" do
    server = AccessSpec.server(workflow_engine: true)
    dotted = {name: "eng-bad", version: 1, task_queue: "eng-q", queries: {} of String => String,
              nodes: [{name: "charge.card", kind: "step", references: ["${input}"]}]}
    2.times do # the second attempt is refused too: the first did not leave a claim behind
      reply = ApiSpec.post("/api/v1/sdk/blueprints", {name: "eng-bad", sdk_language: "python", blueprint: dotted},
        headers: EngineSpec::HEADERS, on: server)
      reply.status.should eq(422)
      reply.body.should contain("cannot run on the workflow engine")
    end
  end

  it "keeps the engine's activity lists out of SDK queues" do
    server = AccessSpec.server(workflow_engine: true)
    ApiSpec.post("/api/v1/sdk/jobs", {queue: "wf_activities:eng-q", job_type: "T", payload: {a: 1}},
      headers: EngineSpec::HEADERS, on: server).status.should eq(422)
    ApiSpec.post("/api/v1/sdk/tasks/poll", {worker_id: "w", task_queues: ["wf_activities"], max_tasks: 1},
      headers: EngineSpec::HEADERS, on: server).status.should eq(422)
  end

  it "drops an unreadable entry on a step list instead of holding its lease" do
    server = AccessSpec.server(workflow_engine: true)
    redis = ApiSpec.store.redis
    redis.rpush("wf_activities:eng-q", %({"jid":"x","workflow_id":"nope","step_id":"s","kind":"activity"}))
    reply = ApiSpec.post("/api/v1/sdk/tasks/poll", {worker_id: "w", task_queues: ["eng-q"], max_tasks: 1},
      headers: EngineSpec::HEADERS, on: server)
    reply.status.should eq(200)
    reply.json["tasks"].as_a.should be_empty
    redis.llen("joobq:processing:wf_activities:eng-q").should eq(0)
    redis.zcard("joobqui:sdk:leases").should eq(0)
  end
end

describe "SDK blueprint step options (E3.3)" do
  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    AccessSpec.reset
  end

  options_blueprint = {name: "opt-flow", version: 1, task_queue: "eng-q", timeout_ms: 600_000, queries: {} of String => String, nodes: [
    {name: "par", kind: "parallel", children: [
      {name: "x", kind: "step", timeout_ms: 5_000, heartbeat_ms: 2_000, schedule_to_start_ms: 60_000},
      {name: "y", kind: "step", after: ["x"], retry: {attempts: 3, initial_ms: 10, non_retryable: ["CardDeclined"]}},
    ]},
  ]}

  it "compiles after:, step time limits, non_retryable and the workflow timeout into the engine definition" do
    server = AccessSpec.server(workflow_engine: true)
    reg = ApiSpec.post("/api/v1/sdk/blueprints", {name: "opt-flow", sdk_language: "python", blueprint: options_blueprint},
      headers: EngineSpec::HEADERS, on: server)
    reg.status.should eq(200)
    definition = JSON.parse(ApiSpec.store.redis.get("joobq_pro:wf:def:opt-flow:#{reg.json["definition"].as_s}").not_nil!)
    definition["timeout_ms"].as_i64.should eq(600_000)
    steps = definition["steps"].as_a.to_h { |step| {step["id"].as_s, step} }
    {steps["x"]["timeout_ms"].as_i64, steps["x"]["heartbeat_ms"].as_i64, steps["x"]["schedule_to_start_ms"].as_i64}
      .should eq({5_000, 2_000, 60_000})
    steps["x"]["depends_on"].as_a.should be_empty
    steps["y"]["depends_on"].as_a.map(&.as_s).should eq(["x"]) # a parallel branch that waits for its sibling
    steps["y"]["timeout_ms"].as_i64.should eq(JoobQUI::Api::SdkBlueprints::STEP_TIMEOUT_MS)
    steps["y"]["retry"]["non_retryable"].as_a.map(&.as_s).should eq(["CardDeclined"])
  end

  it "refuses an after: that names an unknown step or makes a cycle" do
    server = AccessSpec.server(workflow_engine: true)
    unknown = {name: "bad-after", version: 1, nodes: [{name: "a", kind: "step", after: ["nope"]}]}
    ApiSpec.post("/api/v1/sdk/blueprints", {name: "bad-after", sdk_language: "python", blueprint: unknown},
      headers: EngineSpec::HEADERS, on: server).status.should eq(422)
    cycle = {name: "cyc-after", version: 1, nodes: [{name: "a", kind: "step", after: ["b"]}, {name: "b", kind: "step"}]}
    ApiSpec.post("/api/v1/sdk/blueprints", {name: "cyc-after", sdk_language: "python", blueprint: cycle},
      headers: EngineSpec::HEADERS, on: server).status.should eq(422)
    group = {name: "grp-after", version: 1, nodes: [{name: "a", kind: "step"},
                                                    {name: "g", kind: "parallel", after: ["a"], children: [{name: "b", kind: "step"}]}]}
    ApiSpec.post("/api/v1/sdk/blueprints", {name: "grp-after", sdk_language: "python", blueprint: group},
      headers: EngineSpec::HEADERS, on: server).status.should eq(422)
    short = {name: "short-hb", version: 1, nodes: [{name: "a", kind: "step", heartbeat_ms: 10}]}
    ApiSpec.post("/api/v1/sdk/blueprints", {name: "short-hb", sdk_language: "python", blueprint: short},
      headers: EngineSpec::HEADERS, on: server).status.should eq(422)
  end

  it "refuses an after: cycle also when the engine is off (the blueprint is never compiled then)" do
    server = AccessSpec.server(workflow_engine: false)
    cycle = {name: "cyc-off", version: 1, nodes: [{name: "a", kind: "step", after: ["b"]}, {name: "b", kind: "step"}]}
    reply = ApiSpec.post("/api/v1/sdk/blueprints", {name: "cyc-off", sdk_language: "python", blueprint: cycle},
      headers: EngineSpec::HEADERS, on: server)
    reply.status.should eq(422)
    reply.json["error"]["message"].as_s.should contain("cycle")
  end

  it "counts only the single-lease heartbeat as a beat: batch renewals keep the lease but let heartbeat_ms fire" do
    server = AccessSpec.server(workflow_engine: true)
    conductor = server.conductor.not_nil!
    conductor.start
    begin
      hb = {name: "hb-flow", version: 1, task_queue: "eng-q", queries: {} of String => String, nodes: [
        {name: "x", kind: "step", heartbeat_ms: 1_000, retry: {attempts: 2, initial_ms: 10}},
      ]}
      ApiSpec.post("/api/v1/sdk/blueprints", {name: "hb-flow", sdk_language: "python", blueprint: hb},
        headers: EngineSpec::HEADERS, on: server).status.should eq(200)
      ApiSpec.post("/api/v1/sdk/workflows", {name: "hb-flow", id: "hb-1", input: {} of String => String},
        headers: EngineSpec::HEADERS, on: server).status.should eq(201)

      first = EngineSpec.take(server)
      first["attempt"].as_i.should eq(1)
      second = nil
      deadline = Time.instant + 10.seconds
      until second # the worker's own renewals only: the engine times the attempt out and sends attempt 2
        renewal = ApiSpec.post("/api/v1/sdk/tasks/heartbeat", {worker_id: "py-eng-1", lease_ttl_ms: 30_000,
                                                               leases: [{token: first["lease_token"].as_s}]}, headers: EngineSpec::HEADERS, on: server)
        renewal.status.should eq(200)
        renewal.json["leases"][0]["error"].raw.should be_nil
        renewal.json["leases"][0]["cancel_requested"].as_bool.should be_false
        poll = ApiSpec.post("/api/v1/sdk/tasks/poll", {worker_id: "py-eng-1", task_queues: ["eng-q"], max_tasks: 1, timeout_ms: 300},
          headers: EngineSpec::HEADERS, on: server)
        second = poll.json["tasks"].as_a.first?
        raise "the heartbeat timeout never fired" if Time.instant > deadline
      end
      second["attempt"].as_i.should eq(2)

      12.times do # beats through the single-lease route keep attempt 2 alive past heartbeat_ms
        ApiSpec.post("/api/v1/sdk/tasks/#{second["lease_token"].as_s}/heartbeat", {worker_id: "py-eng-1", lease_ttl_ms: 30_000},
          headers: EngineSpec::HEADERS, on: server).status.should eq(200)
        sleep 250.milliseconds
      end
      EngineSpec.complete(server, second, {ok: true})["status"].as_s.should eq("completed")
    ensure
      conductor.stop
    end
  end

  it "ends a step at once on a non_retryable error type, and tells the worker the step's heartbeat_ms" do
    server = AccessSpec.server(workflow_engine: true)
    conductor = server.conductor.not_nil!
    conductor.start
    begin
      ApiSpec.post("/api/v1/sdk/blueprints", {name: "opt-flow", sdk_language: "python", blueprint: options_blueprint},
        headers: EngineSpec::HEADERS, on: server).status.should eq(200)
      ApiSpec.post("/api/v1/sdk/workflows", {name: "opt-flow", id: "opt-1", input: {} of String => String},
        headers: EngineSpec::HEADERS, on: server).status.should eq(201)
      x = EngineSpec.take(server)
      x["step_id"].as_s.should eq("x")
      x["heartbeat_ms"].as_i64.should eq(2_000)
      EngineSpec.complete(server, x, {ok: true})
      y = EngineSpec.take(server)
      {y["step_id"].as_s, y["heartbeat_ms"].raw}.should eq({"y", nil})
      EngineSpec.fail(server, y, retryable: true) # CardDeclined, which the policy lists as non-retryable

      deadline = Time.instant + 10.seconds
      until EngineSpec.status(server, "opt-1") == "failed"
        raise "the run did not fail" if Time.instant > deadline
        sleep 50.milliseconds
      end
      history = ApiSpec.get("/api/v1/workflows/opt-1/history", headers: EngineSpec::HEADERS, on: server).json["items"].as_a
      history.count { |event| event["type"].as_s == "step_started" && event["step_id"]?.try(&.as_s) == "y" }.should eq(1)
    ensure
      conductor.stop
    end
  end
end
