require "./workflow_support"

# The gateway's wake-ups and batched calls (templates/sdks/CONTRACT.md, "Worker loop" and "Batched calls").
module SdkThroughputSpec
  HEADERS = {"Authorization" => "Bearer #{ApiSpec::TOKEN}"}
  ROUNDS  = 7

  def self.post(path : String, body) : ApiSpec::Reply
    ApiSpec.post(path, body, headers: HEADERS, on: AccessSpec.api)
  end

  def self.enqueue(queue : String, **fields) : String
    reply = post("/api/v1/sdk/jobs", {queue: queue, job_type: "T", payload: {a: 1}}.merge(fields))
    reply.status.should eq(201)
    reply.json["jid"].as_s
  end

  def self.poll(queue : String, max : Int32 = 5, ttl : Int32 = 30_000, worker : String = "w-tp") : Array(JSON::Any)
    reply = post("/api/v1/sdk/tasks/poll", {worker_id: worker, task_queues: [queue], max_tasks: max, lease_ttl_ms: ttl})
    reply.status.should eq(200)
    reply.json["tasks"].as_a
  end

  # How long a waiting long poll took to return once a job was enqueued, in milliseconds: `waiting` runs the poll
  # (in a fiber), `wake` enqueues once the poll is waiting.
  def self.wake_latency(waiting : -> Int32, wake : -> Nil) : Float64
    done = Channel(Int32).new(1)
    spawn { done.send(waiting.call) }
    # The poll found nothing and waits. A random pause, so the enqueue does not land at the same point of a timer every round.
    sleep (40 + Random.rand(50)).milliseconds
    started = Time.instant
    wake.call
    claimed = done.receive
    claimed.should eq(1)
    (Time.instant - started).total_milliseconds
  end

  # At least ROUNDS - 1 of ROUNDS wake-ups within `limit` ms: a poll that looks at Redis every 50 ms answers within
  # 15 ms about 3 times in 10, so it passes this check about once in 250 runs.
  def self.assert_prompt(latencies : Array(Float64), limit : Float64 = 15.0) : Nil
    prompt = latencies.count { |ms| ms <= limit }
    fail "wake-ups #{latencies.map(&.round(1))} ms: #{prompt} of #{latencies.size} within #{limit} ms" if prompt < latencies.size - 1
  end

  def self.second_gateway : JoobQUI::Api::Resources::SdkGateway
    store = ApiSpec.store
    workflows = JoobQPro::Workflows::Store.new(store.redis)
    JoobQUI::Api::Resources::SdkGateway.new(store, workflows, JoobQPro::Workflows::Client.new(workflows))
  end
end

describe "SDK gateway wake-ups" do
  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    AccessSpec.reset
  end

  it "wakes a waiting long poll within about 10 ms of an enqueue" do
    latencies = (1..SdkThroughputSpec::ROUNDS).map do |round|
      SdkThroughputSpec.wake_latency(
        -> { SdkThroughputSpec.post("/api/v1/sdk/tasks/poll", {worker_id: "w-tp", task_queues: ["tp-wake"], max_tasks: 1, timeout_ms: 3_000}).json["tasks"].as_a.size },
        -> { SdkThroughputSpec.enqueue("tp-wake", jid: "wake-#{round}"); nil })
    end
    SdkThroughputSpec.assert_prompt(latencies)
  end

  it "wakes a poll waiting on another gateway instance that shares the Redis" do
    other = SdkThroughputSpec.second_gateway.start
    begin
      sleep 500.milliseconds # its Redis subscription is up
      latencies = (1..SdkThroughputSpec::ROUNDS).map do |round|
        SdkThroughputSpec.wake_latency(
          -> { other.poll_tasks(JoobQUI::Api::Endpoints::Sdk::PollTasksRequest.new("w-other", ["tp-other"], 1, 3_000_i64)).tasks.size },
          -> { SdkThroughputSpec.enqueue("tp-other", jid: "other-#{round}"); nil })
      end
      SdkThroughputSpec.assert_prompt(latencies)
    ensure
      other.stop
    end
  end

  it "still finds a task whose notification was lost, at the fallback check" do
    done = Channel(Int32).new(1)
    spawn do
      reply = SdkThroughputSpec.post("/api/v1/sdk/tasks/poll", {worker_id: "w-tp", task_queues: ["tp-lost"], max_tasks: 1, timeout_ms: 5_000})
      done.send(reply.json["tasks"].as_a.size)
    end
    sleep 40.milliseconds
    started = Time.instant
    # Straight into Redis: nothing announces it.
    ApiSpec.store.redis.rpush(JoobQ::Keys.queue("tp-lost"), {jid: "lost-1", queue: "tp-lost", type: "T", payload: {} of String => String, retries: 0, max_retries: 0}.to_json)
    done.receive.should eq(1)
    waited = Time.instant - started
    waited.should be < 1.5.seconds # the fallback check runs every second
  end
end

describe "SDK gateway batched calls" do
  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    AccessSpec.reset
  end

  it "settles a batch of outcomes item by item, as the single-task routes would" do
    done = SdkThroughputSpec.enqueue("tp-ack", jid: "ack-done", max_retries: 1)
    retried = SdkThroughputSpec.enqueue("tp-ack", jid: "ack-retry", max_retries: 1)
    dead = SdkThroughputSpec.enqueue("tp-ack", jid: "ack-dead", max_retries: 1)
    tasks = SdkThroughputSpec.poll("tp-ack").to_h { |t| {t["id"].as_s, t["lease_token"].as_s} }
    tasks.size.should eq(3)

    reply = SdkThroughputSpec.post("/api/v1/sdk/tasks/ack", {worker_id: "w-tp", items: [
      {token: tasks[done], outcome: "complete", output: {ok: true}},
      {token: tasks[retried], outcome: "fail", error_class: "Flaky", error_message: "try again", retryable: true, sdk_language: "python"},
      {token: "no-such-lease", outcome: "complete"},
      {token: tasks[dead], outcome: "fail", error_class: "Fatal", error_message: "give up", retryable: false, sdk_language: "python",
       stack_frames: [{file: "w.py", line: 3, function: "run"}]},
    ]})
    reply.status.should eq(200)
    results = reply.json["results"].as_a
    results.map { |r| r["status"].as_s }.should eq(["completed", "retrying", "error", "dead"])
    results[2]["lease_token"].as_s.should eq("no-such-lease")
    results[2]["error"]["code"].as_s.should eq("not_found")
    results.values_at(0, 1, 3).each { |r| r["error"].raw.should be_nil }

    # A retryable failure is re-enqueued through the delayed set with exponential backoff, not straight onto the
    # queue, so it is not claimable until the sweeper promotes it.
    SdkThroughputSpec.poll("tp-ack").should be_empty
    AccessSpec.api.sdk_gateway.sweep(Time.utc.to_unix_ms + 5_000)
    again = SdkThroughputSpec.poll("tp-ack")
    again.map { |t| t["id"].as_s }.should eq([retried])
    again[0]["attempt"].as_i.should eq(2)
    dlq = ApiSpec.get("/api/v1/dlq", headers: SdkThroughputSpec::HEADERS, on: AccessSpec.api).json["items"].as_a
    entry = dlq.find { |d| d["jid"].as_s == dead }.not_nil!
    entry["job"]["error"]["type"].as_s.should eq("Fatal")
    entry["job"]["error"]["stack_frames"][0]["file"].as_s.should eq("w.py")
    dlq.any? { |d| d["jid"].as_s == done }.should be_false

    # A settled lease is gone: acknowledging it again fails that item only.
    twice = SdkThroughputSpec.post("/api/v1/sdk/tasks/ack", {worker_id: "w-tp", items: [{token: tasks[done], outcome: "complete"}]})
    twice.json["results"][0]["error"]["code"].as_s.should eq("not_found")
  end

  it "refuses a malformed item without settling it, and an empty or oversized batch outright" do
    SdkThroughputSpec.enqueue("tp-ack-bad", jid: "bad-1")
    token = SdkThroughputSpec.poll("tp-ack-bad")[0]["lease_token"].as_s
    reply = SdkThroughputSpec.post("/api/v1/sdk/tasks/ack", {worker_id: "w-tp", items: [{token: token, outcome: "fail"}]})
    reply.json["results"][0]["error"]["code"].as_s.should eq("invalid_request")
    SdkThroughputSpec.post("/api/v1/sdk/tasks/ack", {worker_id: "w-tp", items: [{token: token, outcome: "explode"}]})
      .json["results"][0]["error"]["code"].as_s.should eq("invalid_request")
    # Still leased: it can be settled.
    SdkThroughputSpec.post("/api/v1/sdk/tasks/ack", {worker_id: "w-tp", items: [{token: token, outcome: "complete"}]})
      .json["results"][0]["status"].as_s.should eq("completed")

    SdkThroughputSpec.post("/api/v1/sdk/tasks/ack", {worker_id: "w-tp", items: [] of String}).status.should eq(422)
    many = (1..101).map { |i| {token: "t#{i}", outcome: "complete"} }
    SdkThroughputSpec.post("/api/v1/sdk/tasks/ack", {worker_id: "w-tp", items: many}).status.should eq(422)
  end

  it "takes a NUL character in arguments, outputs and stack traces, so one result does not lose its whole batch" do
    written = SdkThroughputSpec.enqueue("tp-ack-nul", jid: "nul-done", payload: {text: "a\u0000b"})
    dead = SdkThroughputSpec.enqueue("tp-ack-nul", jid: "nul-dead")
    plain = SdkThroughputSpec.enqueue("tp-ack-nul", jid: "nul-plain")
    tasks = SdkThroughputSpec.poll("tp-ack-nul").to_h { |task| {task["id"].as_s, task} }
    tasks[written]["payload"]["text"].as_s.should eq("a\u0000b")

    reply = SdkThroughputSpec.post("/api/v1/sdk/tasks/ack", {worker_id: "w-tp", items: [
      {token: tasks[written]["lease_token"], outcome: "complete", output: "c\u0000d"},
      {token: tasks[dead]["lease_token"], outcome: "fail", error_class: "E", error_message: "bad \u0000 byte", retryable: false, raw_stacktrace: "at \u0000"},
      {token: tasks[plain]["lease_token"], outcome: "complete"},
    ]})
    reply.status.should eq(200)
    reply.json["results"].as_a.map(&.["status"].as_s).should eq(["completed", "dead", "completed"])
  end

  it "renews every lease of a worker in one heartbeat, and reports a lease that is gone" do
    SdkThroughputSpec.enqueue("tp-hb", jid: "hb-1")
    SdkThroughputSpec.enqueue("tp-hb", jid: "hb-2")
    tokens = SdkThroughputSpec.poll("tp-hb", ttl: 2_000).map { |t| t["lease_token"].as_s }
    tokens.size.should eq(2)
    before = Time.utc.to_unix_ms

    reply = SdkThroughputSpec.post("/api/v1/sdk/tasks/heartbeat", {worker_id: "w-tp", lease_ttl_ms: 60_000,
                                                                   leases: tokens.map { |t| {token: t} } + [{token: "gone"}]})
    reply.status.should eq(200)
    leases = reply.json["leases"].as_a
    leases.size.should eq(3)
    leases[0, 2].each do |lease|
      lease["error"].raw.should be_nil
      lease["cancel_requested"].as_bool.should be_false
      lease["lease_until_ms"].as_i64.should be >= before + 59_000
    end
    leases[2]["error"]["code"].as_s.should eq("not_found")

    # Renewed: the sweeper leaves them alone once their first deadline has passed.
    AccessSpec.api.sdk_gateway.reap_expired_leases(before + 5_000).should eq(0)
    other = SdkThroughputSpec.post("/api/v1/sdk/tasks/heartbeat", {worker_id: "w-intruder", leases: [{token: tokens[0]}]})
    other.json["leases"][0]["error"]["code"].as_s.should eq("lease_owner_mismatch")
  end

  it "enqueues a batch of jobs, sealing the sealed fields and parking the delayed ones" do
    key_b64 = Base64.strict_encode(Bytes.new(32, 7_u8))
    JoobQ.config.payload_keys = JoobQ::Encryption::Keys.parse("k1:#{key_b64}", "JOOBQUI_PAYLOAD_KEYS")
    reply = SdkThroughputSpec.post("/api/v1/sdk/jobs/batch", {jobs: [
      {queue: "tp-batch", job_type: "Card", jid: "b-1", payload: {card: "4111111111111111", amount: 5}, encrypt_fields: ["card"]},
      {queue: "tp-batch", job_type: "Plain", jid: "b-2", payload: {n: 2}},
      {queue: "tp-batch", job_type: "Later", jid: "b-3", delay_ms: 60_000},
      {queue: "tp-batch", job_type: "Plain", payload: {n: 3}, unique_key: "once"},
      {queue: "tp-batch", job_type: "Plain", payload: {n: 4}, unique_key: "once"},
    ]})
    reply.status.should eq(201)
    jobs = reply.json["jobs"].as_a
    jobs.map { |j| j["status"].as_s }.should eq(["enqueued", "enqueued", "scheduled", "enqueued", "deduplicated"])
    jobs[4]["jid"].as_s.should eq(jobs[3]["jid"].as_s)

    stored = ApiSpec.store.redis.lrange(JoobQ::Keys.queue("tp-batch"), 0, -1).map(&.to_s)
    stored.size.should eq(3)
    stored[0].should_not contain("4111111111111111")
    ApiSpec.store.redis.zcard(JoobQ::RedisStore::DELAYED_SET).should eq(1)

    tasks = SdkThroughputSpec.poll("tp-batch")
    tasks.map { |t| t["id"].as_s }.first(2).should eq(["b-1", "b-2"])
    tasks[0]["payload"]["card"].as_s.should eq("4111111111111111")
    tasks[0]["payload"]["amount"].as_i.should eq(5)

    entry = AccessSpec.audit.events.find { |e| e.action == "sdk.job.enqueue_batch" }.not_nil!
    entry.target.should eq("5 jobs")
  end

  it "refuses the whole batch when one job is invalid, naming it" do
    reply = SdkThroughputSpec.post("/api/v1/sdk/jobs/batch", {jobs: [
      {queue: "tp-batch-bad", job_type: "Ok"},
      {queue: "", job_type: "Bad"},
    ]})
    reply.status.should eq(422)
    reply.json["error"]["message"].as_s.should contain("jobs[1]")
    ApiSpec.store.redis.llen(JoobQ::Keys.queue("tp-batch-bad")).should eq(0)
  end
end
