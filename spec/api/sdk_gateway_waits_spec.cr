require "./workflow_support"

# The gateway's durable waits, durable progress, lease expiry and delayed jobs (templates/sdks/CONTRACT.md).
module SdkWaitsSpec
  HEADERS = {"Authorization" => "Bearer #{ApiSpec::TOKEN}"}

  def self.post(path : String, body) : ApiSpec::Reply
    ApiSpec.post(path, body, headers: HEADERS, on: AccessSpec.api)
  end

  def self.gateway : JoobQUI::Api::Resources::SdkGateway
    AccessSpec.api.sdk_gateway
  end

  def self.start(id : String, queue : String = "sdk-waits") : Nil
    post("/api/v1/sdk/workflows", {name: "sdk-waits-#{id}", id: id, task_queue: queue, input: {order: id}}).status.should eq(201)
  end

  def self.poll(queue : String = "sdk-waits", ttl : Int32 = 30_000) : Array(JSON::Any)
    reply = post("/api/v1/sdk/tasks/poll", {worker_id: "w-waits", task_queues: [queue], max_tasks: 5, lease_ttl_ms: ttl})
    reply.status.should eq(200)
    reply.json["tasks"].as_a
  end

  def self.suspend(token : String, suspend, checkpoints = {"before" => {ok: true}}) : ApiSpec::Reply
    post("/api/v1/sdk/tasks/#{token}/complete", {worker_id: "w-waits", checkpoints: checkpoints, suspend: suspend})
  end

  def self.run(id : String) : JSON::Any
    ApiSpec.get("/api/v1/workflows/#{id}", headers: HEADERS, on: AccessSpec.api).json
  end

  def self.step(id : String, step_id : String) : JSON::Any?
    run(id)["steps"].as_a.find { |s| s["id"].as_s == step_id }
  end

  def self.now : Int64
    Time.utc.to_unix_ms
  end
end

describe "SDK gateway durable waits" do
  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    AccessSpec.reset
  end

  it "parks a run at a signal wait without a lease, and queues it again with the signal's payload" do
    SdkWaitsSpec.start("wait-signal")
    task = SdkWaitsSpec.poll.first
    token = task["lease_token"].as_s

    reply = SdkWaitsSpec.suspend(token, {step_id: "approval", kind: "signal", signal: "approve", timeout_ms: 60_000})
    reply.status.should eq(200)
    reply.json["status"].as_s.should eq("waiting")

    SdkWaitsSpec.step("wait-signal", "approval").not_nil!["status"].as_s.should eq("waiting")
    SdkWaitsSpec.step("wait-signal", "before").not_nil!["status"].as_s.should eq("completed")
    SdkWaitsSpec.run("wait-signal")["status"].as_s.should eq("running")
    SdkWaitsSpec.poll.should be_empty # the worker holds nothing while the run waits
    SdkWaitsSpec.post("/api/v1/sdk/tasks/#{token}/heartbeat", {worker_id: "w-waits"}).status.should eq(404)

    SdkWaitsSpec.post("/api/v1/sdk/workflows/wait-signal/signal", {name: "approve", payload: {by: "alice"}}).status.should eq(200)
    resumed = SdkWaitsSpec.poll
    resumed.size.should eq(1)
    resumed[0]["workflow_id"].as_s.should eq("wait-signal")
    resumed[0]["checkpoints"]["approval"]["by"].as_s.should eq("alice")
    resumed[0]["checkpoints"]["before"]["ok"].as_bool.should be_true
    SdkWaitsSpec.step("wait-signal", "approval").not_nil!["status"].as_s.should eq("completed")
  end

  it "consumes a signal that arrived before the run reached its wait" do
    SdkWaitsSpec.start("wait-early")
    token = SdkWaitsSpec.poll.first["lease_token"].as_s
    SdkWaitsSpec.post("/api/v1/sdk/workflows/wait-early/signal", {name: "approve", payload: {by: "bob"}}).status.should eq(200)

    SdkWaitsSpec.suspend(token, {step_id: "approval", kind: "signal", signal: "approve"}).json["status"].as_s.should eq("waiting")
    SdkWaitsSpec.poll.first["checkpoints"]["approval"]["by"].as_s.should eq("bob")
  end

  it "resumes a signal sent from the console on the next sweep" do
    SdkWaitsSpec.start("wait-console")
    token = SdkWaitsSpec.poll.first["lease_token"].as_s
    SdkWaitsSpec.suspend(token, {step_id: "approval", kind: "signal", signal: "approve"})
    SdkWaitsSpec.post("/api/v1/workflows/wait-console/signal", {name: "approve", payload: {by: "carol"}}).status.should eq(204)

    SdkWaitsSpec.gateway.sweep
    SdkWaitsSpec.poll.first["checkpoints"]["approval"]["by"].as_s.should eq("carol")
  end

  it "fires a timer at its deadline and not before" do
    SdkWaitsSpec.start("wait-timer")
    token = SdkWaitsSpec.poll.first["lease_token"].as_s
    started = SdkWaitsSpec.now
    SdkWaitsSpec.suspend(token, {step_id: "pause", kind: "timer", duration_ms: 5_000}).json["status"].as_s.should eq("waiting")

    SdkWaitsSpec.gateway.sweep(now: started + 1_000)
    SdkWaitsSpec.poll.should be_empty
    SdkWaitsSpec.gateway.sweep(now: started + 6_000)
    task = SdkWaitsSpec.poll.first
    task["checkpoints"]["pause"]["timer"].as_s.should eq("pause")
    task["checkpoints"]["pause"]["fired_at"].as_i64.should be >= started + 5_000
  end

  it "fails a signal wait at its timeout and tells the worker in timed_out" do
    SdkWaitsSpec.start("wait-timeout")
    token = SdkWaitsSpec.poll.first["lease_token"].as_s
    started = SdkWaitsSpec.now
    SdkWaitsSpec.suspend(token, {step_id: "approval", kind: "signal", signal: "approve", timeout_ms: 1_000})

    SdkWaitsSpec.gateway.sweep(now: started + 2_000)
    task = SdkWaitsSpec.poll.first
    task["timed_out"].as_a.map(&.as_s).should eq(["approval"])
    task["checkpoints"].as_h.has_key?("approval").should be_false
    step = SdkWaitsSpec.step("wait-timeout", "approval").not_nil!
    step["status"].as_s.should eq("failed")
    step["error"]["type"].as_s.should eq("SignalTimeout")
  end

  it "refuses a suspend that names the reserved signal, an unknown kind, or a job lease" do
    SdkWaitsSpec.start("wait-bad")
    token = SdkWaitsSpec.poll.first["lease_token"].as_s
    SdkWaitsSpec.suspend(token, {step_id: "a", kind: "signal", signal: JoobQUI::Api::Resources::SdkGateway::POLYGLOT_SIGNAL}).status.should eq(422)
    SdkWaitsSpec.suspend(token, {step_id: "a", kind: "sleep"}).status.should eq(422)
    SdkWaitsSpec.suspend(token, {step_id: "execute", kind: "timer", duration_ms: 10}).status.should eq(422)

    SdkWaitsSpec.post("/api/v1/sdk/jobs", {queue: "sdk-waits-jobs", job_type: "T", payload: {a: 1}}).status.should eq(201)
    job_token = SdkWaitsSpec.poll("sdk-waits-jobs").first["lease_token"].as_s
    SdkWaitsSpec.suspend(job_token, {step_id: "a", kind: "timer", duration_ms: 10}).status.should eq(422)
  end

  it "records the checkpoints a heartbeat carries, so a run taken over resumes after them" do
    SdkWaitsSpec.start("wait-progress")
    token = SdkWaitsSpec.poll.first["lease_token"].as_s
    SdkWaitsSpec.post("/api/v1/sdk/tasks/#{token}/heartbeat", {worker_id: "w-waits", checkpoints: {"first" => {n: 1}}}).status.should eq(200)
    SdkWaitsSpec.step("wait-progress", "first").not_nil!["output"]["n"].as_i.should eq(1)
  end
end

describe "SDK gateway lease expiry and delayed jobs" do
  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    AccessSpec.reset
  end

  it "queues a job again when its lease passes, using a retry, and refuses the late outcome" do
    SdkWaitsSpec.post("/api/v1/sdk/jobs", {queue: "sdk-lease", job_type: "T", payload: {a: 1}, max_retries: 2}).status.should eq(201)
    first = SdkWaitsSpec.poll("sdk-lease", ttl: 1_000).first
    first["attempt"].as_i.should eq(1)

    SdkWaitsSpec.gateway.sweep(now: SdkWaitsSpec.now + 2_000)
    again = SdkWaitsSpec.poll("sdk-lease").first
    again["id"].as_s.should eq(first["id"].as_s)
    again["attempt"].as_i.should eq(2)
    SdkWaitsSpec.post("/api/v1/sdk/tasks/#{first["lease_token"].as_s}/complete", {worker_id: "w-waits"}).status.should eq(404)
    SdkWaitsSpec.post("/api/v1/sdk/tasks/#{again["lease_token"].as_s}/complete", {worker_id: "w-waits"}).json["status"].as_s.should eq("completed")
  end

  it "sends a job with no retry left to the dead letter queue as LeaseExpired" do
    jid = SdkWaitsSpec.post("/api/v1/sdk/jobs", {queue: "sdk-lease", job_type: "T", max_retries: 0}).json["jid"].as_s
    SdkWaitsSpec.poll("sdk-lease", ttl: 1_000)
    SdkWaitsSpec.gateway.sweep(now: SdkWaitsSpec.now + 2_000)

    SdkWaitsSpec.poll("sdk-lease").should be_empty
    dead = ApiSpec.get("/api/v1/dlq", headers: SdkWaitsSpec::HEADERS, on: AccessSpec.api).json["items"].as_a.find { |d| d["jid"].as_s == jid }
    dead.not_nil!.to_json.should contain("LeaseExpired")
  end

  it "queues an SDK workflow task again when its worker dies, keeping the run open" do
    SdkWaitsSpec.start("lease-wf")
    SdkWaitsSpec.poll(ttl: 1_000).first["attempt"].as_i.should eq(1)
    SdkWaitsSpec.gateway.sweep(now: SdkWaitsSpec.now + 2_000)
    SdkWaitsSpec.poll.first["attempt"].as_i.should eq(2)
    SdkWaitsSpec.run("lease-wf")["status"].as_s.should eq("running")
  end

  it "promotes a delayed SDK job when it is due, without a JoobQ worker process" do
    SdkWaitsSpec.post("/api/v1/sdk/jobs", {queue: "sdk-delay", job_type: "T", delay_ms: 5_000}).json["status"].as_s.should eq("scheduled")
    SdkWaitsSpec.gateway.sweep(now: SdkWaitsSpec.now)
    SdkWaitsSpec.poll("sdk-delay").should be_empty
    SdkWaitsSpec.gateway.sweep(now: SdkWaitsSpec.now + 6_000)
    SdkWaitsSpec.poll("sdk-delay").size.should eq(1)
  end

  # script/sdk-conformance's job_delayed_sealed: the delay counts from no earlier than the enqueue call, to the
  # millisecond, for one job and for a batch, and a sweep a millisecond before the due time leaves the job parked.
  it "never makes a delayed SDK job due before the enqueue call plus its delay" do
    redis = ApiSpec.store.redis
    before = SdkWaitsSpec.now
    SdkWaitsSpec.post("/api/v1/sdk/jobs", {queue: "sdk-due", job_type: "One", delay_ms: 1_500}).status.should eq(201)
    SdkWaitsSpec.post("/api/v1/sdk/jobs/batch", {jobs: [{queue: "sdk-due", job_type: "Two", delay_ms: 1_500},
                                                        {queue: "sdk-due", job_type: "Three", delay_ms: 1_501}]}).status.should eq(201)
    parked = redis.zrange(JoobQ::RedisStore::DELAYED_SET, 0, -1, with_scores: true).map(&.to_s).each_slice(2).map do |pair|
      {JSON.parse(pair[0]), pair[1].to_f.to_i64}
    end.to_a
    parked.size.should eq(3)
    parked.each do |job, due|
      enqueued_at = job["enqueued_at"].as_i64
      enqueued_at.should be >= before
      delay = job["type"].as_s == "Three" ? 1_501_i64 : 1_500_i64
      due.should eq(enqueued_at + delay)
    end

    first_due = parked.min_of(&.[1])
    SdkWaitsSpec.gateway.sweep(now: first_due - 1)
    SdkWaitsSpec.poll("sdk-due").should be_empty
    redis.zcard(JoobQ::RedisStore::DELAYED_SET).should eq(3)
    SdkWaitsSpec.gateway.sweep(now: first_due)
    SdkWaitsSpec.poll("sdk-due").map(&.["name"].as_s).sort!.should eq(parked.select { |_, due| due == first_due }.map(&.[0]["type"].as_s).sort!)
  end

  it "gives a sealed field back with its type: a string of digits stays a string" do
    key_b64 = Base64.strict_encode(Bytes.new(32, 7_u8))
    JoobQ.config.payload_keys = JoobQ::Encryption::Keys.parse("k1:#{key_b64}", "JOOBQUI_PAYLOAD_KEYS")
    SdkWaitsSpec.post("/api/v1/sdk/jobs", {queue: "sdk-sealed", job_type: "Card", payload: {card_number: "4111111111111111", n: 7},
                                           encrypt_fields: ["card_number", "n"]}).status.should eq(201)
    payload = SdkWaitsSpec.poll("sdk-sealed").first["payload"]
    payload["card_number"].as_s.should eq("4111111111111111")
    payload["n"].as_i.should eq(7)
  end
end
