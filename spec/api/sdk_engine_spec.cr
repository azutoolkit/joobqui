require "./access_support"

# The joobq-pro engine conducts every SDK workflow. A blueprint is compiled into a real
# definition on its task queue; each step reaches the SDK worker as its own task, and the engine retries, compensates
# and closes the run from the outcomes the worker reports.
module EngineSpec
  HEADERS = {"Authorization" => "Bearer #{ApiSpec::TOKEN}"}
  # The hash `blueprint` had before E3.3: blueprints that use none of the new fields must keep it.
  BLUEPRINT_HASH = "95c321c26e75d812"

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
    server = AccessSpec.server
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
    server = AccessSpec.server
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

  it "ignores the fields of the self-conducted model an older SDK still sends: the step completes" do
    server = AccessSpec.server
    conductor = server.conductor.not_nil!
    conductor.start
    begin
      ApiSpec.post("/api/v1/sdk/blueprints", {name: "eng-flow", sdk_language: "python", blueprint: EngineSpec.blueprint},
        headers: EngineSpec::HEADERS, on: server)
      ApiSpec.post("/api/v1/sdk/workflows", {name: "eng-flow", id: "eng-3", input: {x: 1}}, headers: EngineSpec::HEADERS, on: server)
      a = EngineSpec.take(server)
      reply = ApiSpec.post("/api/v1/sdk/tasks/#{a["lease_token"].as_s}/complete", {worker_id: "py-eng-1", output: {doubled: 2},
                                                                                   checkpoints: {"b" => 1}, suspend: {step_id: "a", kind: "timer", duration_ms: 10}}, headers: EngineSpec::HEADERS, on: server)
      reply.status.should eq(200)
      reply.json["status"].as_s.should eq("completed")
      b = EngineSpec.take(server)
      b["step_id"].as_s.should eq("b")
      b["checkpoints"].as_h.keys.should eq(["a"]) # the engine's own record: a checkpoint a worker sends is not one
    ensure
      conductor.stop
    end
  end

  it "runs parallel branches as two step tasks, claimed by one poll and settled by one ack" do
    server = AccessSpec.server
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
    server = AccessSpec.server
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
    server = AccessSpec.server
    ApiSpec.post("/api/v1/sdk/jobs", {queue: "wf_activities:eng-q", job_type: "T", payload: {a: 1}},
      headers: EngineSpec::HEADERS, on: server).status.should eq(422)
    ApiSpec.post("/api/v1/sdk/tasks/poll", {worker_id: "w", task_queues: ["wf_activities"], max_tasks: 1},
      headers: EngineSpec::HEADERS, on: server).status.should eq(422)
  end

  it "keeps every named namespace's engine queues out of SDK queues, with the default names' answer" do
    server = AccessSpec.server
    default = ApiSpec.post("/api/v1/sdk/tasks/poll", {worker_id: "w", task_queues: ["wf_activities"], max_tasks: 1},
      headers: EngineSpec::HEADERS, on: server)
    default.status.should eq(422)
    default.json["error"]["code"].as_s.should eq("invalid_request")
    default_write = ApiSpec.post("/api/v1/sdk/jobs", {queue: "wf_activities", job_type: "T", payload: {a: 1}},
      headers: EngineSpec::HEADERS, on: server)
    default_write.status.should eq(422)
    default_message = default.json["error"]["message"].as_s
    default_message.should contain("is reserved for the workflow engine")

    # `<ns>.wf_activities`, `<ns>.wf_activities~<set>` and `<ns>.wf_activities:<task queue>`
    ["acme.wf_activities", "acme.wf_activities~b1", "acme.wf_activities:eng-q"].each do |queue|
      polled = ApiSpec.post("/api/v1/sdk/tasks/poll", {worker_id: "w", task_queues: [queue], max_tasks: 1},
        headers: EngineSpec::HEADERS, on: server)
      polled.status.should eq(422)
      polled.json["error"]["code"].as_s.should eq("invalid_request")
      polled.json["error"]["message"].as_s.gsub(queue, "Q").should eq(default_message.gsub("wf_activities", "Q"))

      written = ApiSpec.post("/api/v1/sdk/jobs", {queue: queue, job_type: "T", payload: {a: 1}},
        headers: EngineSpec::HEADERS, on: server)
      written.status.should eq(422)
      written.json["error"]["message"].as_s.gsub(queue, "Q").should eq(default_write.json["error"]["message"].as_s.gsub("wf_activities", "Q"))
    end
  end

  it "judges a queue name by the joobq-pro predicate, not by a bare prefix or substring" do
    refused = ["wf_activities", "wf_activities~b", "wf_activities:q", "wf_activitiesX", "a.wf_activities", "a-b_0.wf_activities:q"]
    refused.each do |queue|
      expect_raises(JoobQUI::Api::Invalid, /reserved for the workflow engine/) do
        JoobQUI::Api::Resources::SdkGateway.refuse_engine_queue!(queue)
      end
    end
    # not the engine's: the name only contains `wf_activities` or is an ordinary queue
    ["my_wf_activities", "wf-activities", "emails"].each do |queue|
      JoobQPro::Workflows::Namespace.engine_queue?(queue).should be_false
      JoobQUI::Api::Resources::SdkGateway.refuse_engine_queue!(queue).should be_nil
    end
  end

  it "drops an unreadable entry on a step list instead of holding its lease" do
    server = AccessSpec.server
    redis = ApiSpec.store.redis
    redis.rpush(JoobQ::Keys.queue("wf_activities:eng-q"), %({"jid":"x","workflow_id":"nope","step_id":"s","kind":"activity"}))
    reply = ApiSpec.post("/api/v1/sdk/tasks/poll", {worker_id: "w", task_queues: ["eng-q"], max_tasks: 1},
      headers: EngineSpec::HEADERS, on: server)
    reply.status.should eq(200)
    reply.json["tasks"].as_a.should be_empty
    redis.llen("joobqui:sdk:processing:wf_activities:eng-q").should eq(0)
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
    server = AccessSpec.server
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
    server = AccessSpec.server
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

  it "refuses an after: cycle in the blueprint's own words, before the engine sees it" do
    server = AccessSpec.server
    cycle = {name: "cyc-off", version: 1, nodes: [{name: "a", kind: "step", after: ["b"]}, {name: "b", kind: "step"}]}
    reply = ApiSpec.post("/api/v1/sdk/blueprints", {name: "cyc-off", sdk_language: "python", blueprint: cycle},
      headers: EngineSpec::HEADERS, on: server)
    reply.status.should eq(422)
    reply.json["error"]["message"].as_s.should contain("cycle")
  end

  it "counts only the single-lease heartbeat as a beat: batch renewals keep the lease but let heartbeat_ms fire" do
    server = AccessSpec.server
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
    server = AccessSpec.server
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

describe "SDK blueprint constructs (E3.3 batch 2a)" do
  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    AccessSpec.reset
  end

  constructs = {name: "cons-flow", version: 1, task_queue: "eng-q", queries: {} of String => String,
                continue_as_new: {input: {n: "${steps.count.output.n}"}, only_if: "${steps.count.output.more}", max_runs: 5},
                nodes: [
                  {name: "count", kind: "step", references: ["${input.n}"]},
                  {name: "hold", kind: "timer", for_ms: 10, compensate: {references: ["${steps.hold.output}"]}},
                  {name: "maybe", kind: "step", only_if: "${steps.count.output.more}"},
                  {name: "kid", kind: "child", workflow: "eng-flow", input: {x: "${steps.count.output.n}"}},
                ]}

  it "compiles child steps, only_if, compensation on waits and continue_as_new into the engine definition" do
    server = AccessSpec.server
    reg = ApiSpec.post("/api/v1/sdk/blueprints", {name: "cons-flow", sdk_language: "python", blueprint: constructs},
      headers: EngineSpec::HEADERS, on: server)
    reg.status.should eq(200)
    definition = JSON.parse(ApiSpec.store.redis.get("joobq_pro:wf:def:cons-flow:#{reg.json["definition"].as_s}").not_nil!)
    steps = definition["steps"].as_a.to_h { |step| {step["id"].as_s, step} }
    steps["hold"]["compensate"]["activity"].as_s.should eq("cons-flow/hold/compensate")
    steps["maybe"]["when"].as_s.should eq("${steps.count.output.more}")
    kid = steps["kid"]
    {kid["kind"].as_s, kid["workflow"].as_s, kid["input"]["x"].as_s}.should eq({"child_workflow", "eng-flow", "${steps.count.output.n}"})
    kid["timeout_ms"]?.try(&.raw).should be_nil
    policy = definition["continue_as_new"]
    {policy["input"]["n"].as_s, policy["when"].as_s, policy["max_runs"].as_i}.should eq({"${steps.count.output.n}", "${steps.count.output.more}", 5})
  end

  it "refuses literal child inputs, conditions that are not references, and constructs on groups" do
    server = AccessSpec.server
    refused = [
      {name: "lit", version: 1, nodes: [{name: "kid", kind: "child", workflow: "x", input: {mode: "fast"}}]},
      {name: "lit2", version: 1, nodes: [{name: "kid", kind: "child", workflow: "x", input: 7}]},
      {name: "unk", version: 1, nodes: [{name: "kid", kind: "child", workflow: "x", input: "${steps.nope.output}"}]},
      {name: "cond", version: 1, nodes: [{name: "a", kind: "step", only_if: "yes"}]},
      {name: "grp", version: 1, nodes: [{name: "g", kind: "sequence", only_if: "${input.go}", children: [{name: "a", kind: "step"}]}]},
      {name: "can", version: 1, continue_as_new: {input: {n: 1}}, nodes: [{name: "a", kind: "step"}]},
      {name: "can2", version: 1, continue_as_new: {max_runs: 0}, nodes: [{name: "a", kind: "step"}]},
      {name: "can3", version: 1, continue_as_new: {input: {n: "${steps.a.output.n}"}, max_events: 1000}, nodes: [{name: "a", kind: "step"}]},
      {name: "can4", version: 1, continue_as_new: {max_events: 2}, nodes: [{name: "a", kind: "step"}, {name: "b", kind: "step"}]},
      {name: "can5", version: 1, continue_as_new: {max_runs: 99_999_999_999}, nodes: [{name: "a", kind: "step"}]},
      {name: "kidretry", version: 1, nodes: [{name: "kid", kind: "child", workflow: "x", retry: {attempts: 3}}]},
      {name: "kidtime", version: 1, nodes: [{name: "kid", kind: "child", workflow: "x", timeout_ms: 1000}]},
      {name: "unkcond", version: 1, nodes: [{name: "a", kind: "step", only_if: "${steps.nope.output}"}]},
      {name: "selfcond", version: 1, nodes: [{name: "a", kind: "step", only_if: "${steps.a.output}"}]},
      {name: "sibcond", version: 1, nodes: [{name: "p", kind: "parallel", children: [
        {name: "a", kind: "step"}, {name: "b", kind: "step", only_if: "${steps.a.output.ok}"},
      ]}]},
      {name: "sibkid", version: 1, nodes: [{name: "p", kind: "parallel", children: [
        {name: "a", kind: "step"}, {name: "kid", kind: "child", workflow: "x", input: "${steps.a.output}"},
      ]}]},
      {name: "grpcomp", version: 1, nodes: [{name: "g", kind: "sequence", compensate: {references: [] of String}, children: [{name: "a", kind: "step"}]}]},
    ]
    refused.each do |blueprint|
      reply = ApiSpec.post("/api/v1/sdk/blueprints", {name: blueprint[:name], sdk_language: "python", blueprint: blueprint},
        headers: EngineSpec::HEADERS, on: server)
      {blueprint[:name], reply.status}.should eq({blueprint[:name], 422})
    end
    # A sibling may be read once `after:` makes it a dependency; an empty `after` on a group is still accepted.
    ok = {name: "sibafter", version: 1, nodes: [{name: "p", kind: "parallel", after: [] of String, children: [
      {name: "a", kind: "step"}, {name: "b", kind: "step", after: ["a"], only_if: "${steps.a.output.ok}"},
    ]}]}
    ApiSpec.post("/api/v1/sdk/blueprints", {name: "sibafter", sdk_language: "python", blueprint: ok},
      headers: EngineSpec::HEADERS, on: server).status.should eq(200)
  end

  it "keeps the hash of a blueprint that uses none of the new fields" do
    server = AccessSpec.server
    reply = ApiSpec.post("/api/v1/sdk/blueprints", {name: "eng-flow", sdk_language: "python", blueprint: EngineSpec.blueprint},
      headers: EngineSpec::HEADERS, on: server)
    reply.json["blueprint_hash"].as_s.should eq(EngineSpec::BLUEPRINT_HASH) # changing it re-versions every SDK workflow
  end

  it "gives a child run the parent's context" do
    server = AccessSpec.server
    conductor = server.conductor.not_nil!
    conductor.start
    begin
      ApiSpec.post("/api/v1/sdk/blueprints", {name: "eng-flow", sdk_language: "python", blueprint: EngineSpec.blueprint},
        headers: EngineSpec::HEADERS, on: server).status.should eq(200)
      parent = {name: "ctx-parent", version: 1, task_queue: "eng-q", queries: {} of String => String,
                nodes: [{name: "kid", kind: "child", workflow: "eng-flow", input: {x: "${input.x}"}}]}
      ApiSpec.post("/api/v1/sdk/blueprints", {name: "ctx-parent", sdk_language: "python", blueprint: parent},
        headers: EngineSpec::HEADERS, on: server).status.should eq(200)
      ApiSpec.post("/api/v1/sdk/workflows", {name: "ctx-parent", id: "ctx-1", input: {x: 4}, context: {tenant_id: "t9"}},
        headers: EngineSpec::HEADERS, on: server).status.should eq(201)
      a = EngineSpec.take(server) # the child's first step
      {a["name"].as_s, a["payload"]["x"].as_i}.should eq({"eng-flow/a", 4})
      a["workflow_id"].as_s.should_not eq("ctx-1")
      a["context"]["tenant_id"].as_s.should eq("t9")
    ensure
      conductor.stop
    end
  end
end

describe "SDK blueprint constructs (E3.3 batch 2b)" do
  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    AccessSpec.reset
  end

  gated = {name: "b2b-flow", version: 1, task_queue: "eng-q", queries: {} of String => String,
           changes: [{id: "fmt", max: 2}],
           updates: {"rename" => {handler: true, validate: "${update.input.name}", message: "name is required", timeout_ms: 5000},
                     "echo" => {result: {got: "${update.input}"}}},
           nodes: [
             {name: "old_way", kind: "step", gate: {change: "fmt", max: 1}},
             {name: "new_way", kind: "step", gate: {change: "fmt", min: 2}},
             {name: "cleanup", kind: "scope", non_cancellable: true, children: [{name: "tidy", kind: "step"}]},
             {name: "optional", kind: "scope", timeout_ms: 60_000, children: [
               {name: "hold", kind: "wait_for", signal: "go", timeout_ms: 60_000},
             ]},
           ]}

  it "compiles scopes, change gates and update handlers into the engine definition" do
    server = AccessSpec.server
    reg = ApiSpec.post("/api/v1/sdk/blueprints", {name: "b2b-flow", sdk_language: "python", blueprint: gated},
      headers: EngineSpec::HEADERS, on: server)
    reg.status.should eq(200)
    definition = JSON.parse(ApiSpec.store.redis.get("joobq_pro:wf:def:b2b-flow:#{reg.json["definition"].as_s}").not_nil!)
    steps = definition["steps"].as_a.to_h { |step| {step["id"].as_s, step} }
    steps["old_way"]["gate"].to_json.should eq(%({"change":"fmt","max":1}))
    steps["new_way"]["gate"]["min"].as_i.should eq(2)
    {steps["tidy"]["scope"].as_s, steps["hold"]["scope"].as_s}.should eq({"cleanup", "optional"})
    steps["new_way"]["scope"]?.should be_nil
    scopes = definition["scopes"].as_a.to_h { |scope| {scope["id"].as_s, scope} }
    scopes["cleanup"]["non_cancellable"].as_bool.should be_true
    scopes["optional"]["timeout_ms"].as_i.should eq(60_000)
    definition["changes"].as_a.map(&.["id"].as_s).should contain("fmt")
    rename = definition["updates"]["rename"]
    {rename["activity"].as_s, rename["validate"].as_s, rename["timeout_ms"].as_i}.should eq({"b2b-flow/@update/rename", "${update.input.name}", 5000})
    definition["updates"]["echo"]["activity"]?.try(&.raw).should be_nil
  end

  it "refuses nested scopes, unknown or bad changes, bad gates and bad update handlers, each for its reason" do
    server = AccessSpec.server
    [
      { {name: "nest", version: 1, nodes: [{name: "s1", kind: "scope", children: [{name: "s2", kind: "scope", children: [{name: "a", kind: "step"}]}]}]}, "do not nest" },
      { {name: "shieldtime", version: 1, nodes: [{name: "s1", kind: "scope", non_cancellable: true, timeout_ms: 10, children: [{name: "a", kind: "step"}]}]}, "cannot time out" },
      { {name: "emptyscope", version: 1, nodes: [{name: "s1", kind: "scope", children: [] of String}]}, "needs children" },
      { {name: "scopeafter", version: 1, nodes: [{name: "a", kind: "step"}, {name: "s1", kind: "scope", after: ["a"], children: [{name: "b", kind: "step"}]}]}, "s1.after is only for" },
      { {name: "unkchange", version: 1, nodes: [{name: "a", kind: "step", gate: {change: "nope", min: 1}}]}, "unknown change" },
      { {name: "openchange", version: 1, changes: [{id: "c"}], nodes: [{name: "a", kind: "step", gate: {change: "c"}}]}, "needs a min or a max" },
      { {name: "nevergate", version: 1, changes: [{id: "c"}], nodes: [{name: "a", kind: "step", gate: {change: "c", min: 5}}]}, "can never match" },
      { {name: "nevergate2", version: 1, changes: [{id: "c", min: 2, max: 3}], nodes: [{name: "a", kind: "step", gate: {change: "c", max: 1}}]}, "can never match" },
      { {name: "minmax", version: 1, changes: [{id: "c", min: 3, max: 2}], nodes: [{name: "a", kind: "step"}]}, "min above max" },
      { {name: "dupchange", version: 1, changes: [{id: "c"}, {id: "c"}], nodes: [{name: "a", kind: "step"}]}, "duplicate change" },
      { {name: "reserved", version: 1, changes: [{id: "blueprint-x"}], nodes: [{name: "a", kind: "step"}]}, "reserved" },
      { {name: "grpgate", version: 1, changes: [{id: "c"}], nodes: [{name: "g", kind: "sequence", gate: {change: "c", min: 1}, children: [{name: "a", kind: "step"}]}]}, "g.gate is only for" },
      { {name: "updlit", version: 1, updates: {"u" => {result: {mode: "fast"}}}, nodes: [{name: "a", kind: "step"}]}, "literal values are not sent" },
      { {name: "updname", version: 1, updates: {"bad name" => {handler: true}}, nodes: [{name: "a", kind: "step"}]}, "is not valid" },
      { {name: "updstep", version: 1, updates: {"u" => {validate: "${steps.nope.output}"}}, nodes: [{name: "a", kind: "step"}]}, "unknown step" },
      { {name: "updtime", version: 1, updates: {"u" => {handler: true, timeout_ms: 0}}, nodes: [{name: "a", kind: "step"}]}, "must be positive" },
      { {name: "updfield", version: 1, updates: {"u" => {validate: "${update.nonsense}"}}, nodes: [{name: "a", kind: "step"}]}, "is not ${update.input" },
      { {name: "updother", version: 1, updates: {"u" => {result: "${updates.nope}"}}, nodes: [{name: "a", kind: "step"}]}, "unknown update" },
      { {name: "updnohandler", version: 1, updates: {"u" => {input: "${update.input}"}}, nodes: [{name: "a", kind: "step"}]}, "are for a handler" },
      { {name: "updnotime", version: 1, updates: {"u" => {timeout_ms: 1000}}, nodes: [{name: "a", kind: "step"}]}, "are for a handler" },
      { {name: "updbare", version: 1, updates: {"u" => {validate: "${update}"}}, nodes: [{name: "a", kind: "step"}]}, "is not ${update.input" },
      { {name: "updresult", version: 1, updates: {"u" => {handler: true, result: "${update.input}"}}, nodes: [{name: "a", kind: "step"}]}, "result is for an update without a handler" },
      { {name: "updmsg", version: 1, updates: {"u" => {message: "no"}}, nodes: [{name: "a", kind: "step"}]}, "set validate" },
      { {name: "nevermax", version: 1, changes: [{id: "c", min: 2, max: 3}], nodes: [{name: "a", kind: "step", gate: {change: "c", max: 2}}]}, "can never match" },
    ].each do |blueprint, reason|
      reply = ApiSpec.post("/api/v1/sdk/blueprints", {name: blueprint[:name], sdk_language: "python", blueprint: blueprint},
        headers: EngineSpec::HEADERS, on: server)
      {blueprint[:name], reply.status}.should eq({blueprint[:name], 422})
      reply.json["error"]["message"].as_s.should contain(reason)
    end
  end

  it "refuses what only the engine rejects (an empty scope inside a group) and releases the claim, so a fixed retry registers" do
    server = AccessSpec.server
    bad = {name: "hollow", version: 1, nodes: [{name: "s1", kind: "scope", children: [{name: "g", kind: "sequence", children: [] of String}]}]}
    first = ApiSpec.post("/api/v1/sdk/blueprints", {name: "hollow", sdk_language: "python", blueprint: bad}, headers: EngineSpec::HEADERS, on: server)
    first.status.should eq(422)
    first.json["error"]["message"].as_s.should contain("workflow engine")
    again = ApiSpec.post("/api/v1/sdk/blueprints", {name: "hollow", sdk_language: "python", blueprint: bad}, headers: EngineSpec::HEADERS, on: server)
    again.status.should eq(422) # not "known": the refused version was not kept
  end

  it "takes the gated step of a new run's version and runs an update handler as an SDK task" do
    server = AccessSpec.server
    conductor = server.conductor.not_nil!
    conductor.start
    begin
      ApiSpec.post("/api/v1/sdk/blueprints", {name: "b2b-flow", sdk_language: "python", blueprint: gated},
        headers: EngineSpec::HEADERS, on: server).status.should eq(200)
      ApiSpec.post("/api/v1/sdk/workflows", {name: "b2b-flow", id: "b2b-1", input: {} of String => String},
        headers: EngineSpec::HEADERS, on: server).status.should eq(201)
      first = EngineSpec.take(server)
      first["name"].as_s.should eq("b2b-flow/new_way") # a new run takes the change's max: old_way is skipped
      EngineSpec.complete(server, first, {ok: true})
      tidy = EngineSpec.take(server)
      tidy["name"].as_s.should eq("b2b-flow/tidy")
      EngineSpec.complete(server, tidy, {ok: true}) # now the run waits for "go" in scope optional

      rejected = ApiSpec.post("/api/v1/sdk/workflows/b2b-1/updates", {name: "rename", input: {name: nil}, wait_ms: 5000},
        headers: EngineSpec::HEADERS, on: server)
      rejected.status.should eq(200)
      {rejected.json["status"].as_s, rejected.json["message"].as_s}.should eq({"rejected", "name is required"})

      echo = ApiSpec.post("/api/v1/sdk/workflows/b2b-1/updates", {name: "echo", input: 7, wait_ms: 5000},
        headers: EngineSpec::HEADERS, on: server)
      {echo.json["status"].as_s, echo.json["result"]["got"].as_i}.should eq({"completed", 7})

      sent = ApiSpec.post("/api/v1/sdk/workflows/b2b-1/updates", {name: "rename", update_id: "u-1", input: {name: "Ada"}, wait_ms: 100},
        headers: EngineSpec::HEADERS, on: server)
      sent.status.should eq(202)
      handler = EngineSpec.take(server)
      {handler["name"].as_s, handler["payload"]["name"].as_s}.should eq({"b2b-flow/@update/rename", "Ada"})
      EngineSpec.complete(server, handler, {renamed: "Ada"})
      done = ApiSpec.post("/api/v1/sdk/workflows/b2b-1/updates", {name: "rename", update_id: "u-1", input: {name: "Ada"}, wait_ms: 5000},
        headers: EngineSpec::HEADERS, on: server)
      {done.status, done.json["status"].as_s, done.json["result"]["renamed"].as_s}.should eq({200, "completed", "Ada"})
    ensure
      conductor.stop
    end
  end

  it "answers 404 for an unknown run and 422 for a wait_ms out of range" do
    server = AccessSpec.server
    ApiSpec.post("/api/v1/sdk/workflows/no-such-run/updates", {name: "u"}, headers: EngineSpec::HEADERS, on: server).status.should eq(404)
    # References the engine knows are accepted: update.name, update.id and another declared update.
    ok = {name: "updok", version: 1, updates: {"a" => {result: {n: "${update.name}", i: "${update.id}"}}, "b" => {validate: "${updates.a}", message: "no"}},
          nodes: [{name: "s", kind: "step"}]}
    ApiSpec.post("/api/v1/sdk/blueprints", {name: "updok", sdk_language: "python", blueprint: ok}, headers: EngineSpec::HEADERS, on: server).status.should eq(200)
    [%({"name":"u","wait_ms":30001}), %({"name":"u","update_id":""}), %({"name":"u","update_id":"#{"x" * 65}"}),
     %({"name":"u","update_id":"has space"})].each do |body|
      reply = ApiSpec.post("/api/v1/sdk/workflows/no-such-run/updates", JSON.parse(body), headers: EngineSpec::HEADERS, on: server)
      {body, reply.status}.should eq({body, 422})
    end
    bad = ApiSpec.post("/api/v1/sdk/workflows/no-such-run/updates", {name: "u", wait_ms: 5}, headers: EngineSpec::HEADERS, on: server)
    bad.status.should eq(422)
    bad.json["error"]["message"].as_s.should contain("wait_ms")
  end

  it "answers 402 pro_required on the update route with no Pro licence" do
    ProLicense.without do
      server = AccessSpec.server
      reply = ApiSpec.post("/api/v1/sdk/workflows/x/updates", {name: "u"}, headers: EngineSpec::HEADERS, on: server)
      reply.status.should eq(402)
      reply.json["error"]["code"].as_s.should eq("pro_required")
    end
  ensure
    ProLicense.install
  end
end
