require "./access_support"

# Pro batches of SDK jobs (`POST /sdk/batches`, `GET /sdk/batches/:id`): every terminal point of a member counts it
# once, and each callback is enqueued once, as a job with the batch's summary in its payload.
module BatchSpec
  HEADERS = {"Authorization" => "Bearer #{ApiSpec::TOKEN}"}
  QUEUE   = "batch-q"
  DONE    = "batch-done"

  def self.post(path : String, body, server : JoobQUI::Api::Server) : ApiSpec::Reply
    ApiSpec.post(path, body, headers: HEADERS, on: server)
  end

  def self.member(n : Int32, **extra)
    {queue: QUEUE, job_type: "Member", payload: {n: n}, max_retries: 0}.merge(extra)
  end

  def self.callback(kind : String)
    {queue: DONE, job_type: "Done", payload: {kind: kind}}
  end

  def self.create(server : JoobQUI::Api::Server, members, callbacks = %w[on_complete on_success on_failure]) : JSON::Any
    body = {"description" => JSON::Any.new("spec batch"), "jobs" => JSON.parse(members.to_json)} of String => JSON::Any
    callbacks.each { |kind| body[kind] = JSON.parse(callback(kind).to_json) }
    reply = post("/api/v1/sdk/batches", body, server)
    reply.status.should eq(201)
    reply.json
  end

  def self.poll(server : JoobQUI::Api::Server, max : Int32 = 10, queue : String = QUEUE, lease_ttl_ms : Int32 = 30_000) : Array(JSON::Any)
    post("/api/v1/sdk/tasks/poll", {worker_id: "w1", task_queues: [queue], max_tasks: max, lease_ttl_ms: lease_ttl_ms}, server)
      .json["tasks"].as_a
  end

  def self.complete(server : JoobQUI::Api::Server, task : JSON::Any) : ApiSpec::Reply
    post("/api/v1/sdk/tasks/#{task["lease_token"].as_s}/complete", {worker_id: "w1", output: {ok: true}}, server)
  end

  def self.fail(server : JoobQUI::Api::Server, task : JSON::Any, retryable : Bool = false) : ApiSpec::Reply
    post("/api/v1/sdk/tasks/#{task["lease_token"].as_s}/fail", {worker_id: "w1", error_class: "Boom", error_message: "boom",
                                                                retryable: retryable, sdk_language: "python", stack_frames: [] of String}, server)
  end

  # The callback jobs waiting on the done queue, by kind.
  def self.callbacks : Hash(String, Array(JSON::Any))
    found = Hash(String, Array(JSON::Any)).new { |h, k| h[k] = [] of JSON::Any }
    ApiSpec.store.redis.lrange(JoobQ::Keys.queue(DONE), 0, -1).each do |raw|
      doc = JSON.parse(raw.to_s)
      found[doc["payload"]["batch"]["kind"].as_s] << doc
    end
    found
  end

  def self.redis
    ApiSpec.store.redis
  end

  # The batch's record as it is in Redis (to see that a read changes nothing).
  def self.snapshot(id : String)
    key = JoobQUI::Api::SdkBatches.key(id)
    {redis.hgetall(key), redis.hgetall(key + ":outcomes"), redis.llen(JoobQ::Keys.queue(DONE))}
  end

  def self.status(server : JoobQUI::Api::Server, id : String) : JSON::Any
    reply = ApiSpec.get("/api/v1/sdk/batches/#{id}", headers: HEADERS, on: server)
    reply.status.should eq(200)
    reply.json
  end
end

describe "SDK Pro batches" do
  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    AccessSpec.reset
  end

  it "answers 402 pro_required without a Pro key, and with a key that does not cover batches" do
    ProLicense.without do
      server = AccessSpec.server
      reply = BatchSpec.post("/api/v1/sdk/batches", {jobs: [BatchSpec.member(1)]}, server)
      {reply.status, reply.json["error"]["code"].as_s}.should eq({402, "pro_required"})
      ApiSpec.get("/api/v1/sdk/batches/x", headers: BatchSpec::HEADERS, on: server).status.should eq(402)
    end
    server = AccessSpec.server # built with every feature; the key below then lacks batches
    JoobQPro::Licensing.key = JoobQUI::Licensing::ProToken.mint(subject: "org_spec", type: JoobQUI::Licensing::ProToken::Type::Paid,
      tier: "team", servers: 3, issued_at: Time.utc, expires_at: Time.utc + 30.days, signing_key: ProLicense::SEED,
      kid: ProLicense::KID, features: ["workflows"], deployment: "spec-deployment")
    JoobQPro::Licensing.validate_license!
    begin
      reply = BatchSpec.post("/api/v1/sdk/batches", {jobs: [BatchSpec.member(1)]}, server)
      {reply.status, reply.json["error"]["code"].as_s}.should eq({402, "pro_required"})
    ensure
      ProLicense.install
    end
    ApiSpec.store.redis.llen(JoobQ::Keys.queue(BatchSpec::QUEUE)).should eq(0)
  end

  it "refuses the whole batch for one bad member or callback, and a member with a unique_key" do
    server = AccessSpec.server
    BatchSpec.post("/api/v1/sdk/batches", {jobs: [] of String}, server).status.should eq(422)
    too_many = (1..1001).map { |n| BatchSpec.member(n) }
    BatchSpec.post("/api/v1/sdk/batches", {jobs: too_many}, server).json["error"]["message"].as_s.should contain("1 to 1000")
    unique = BatchSpec.post("/api/v1/sdk/batches", {jobs: [BatchSpec.member(1), BatchSpec.member(2, unique_key: "k")]}, server)
    {unique.status, unique.json["error"]["code"].as_s}.should eq({422, "batch_member_unique"})
    unique.json["error"]["message"].as_s.should contain("jobs[1]")
    bad = BatchSpec.post("/api/v1/sdk/batches", {jobs: [BatchSpec.member(1), BatchSpec.member(2, max_retries: 500)]}, server)
    {bad.status, bad.json["error"]["message"].as_s.starts_with?("jobs[1]: ")}.should eq({422, true})
    {
      {"on_complete", {encrypt_fields: ["x"]}, "on_complete: a callback may not set encrypt_fields"},
      {"on_success", {unique_key: "k"}, "on_success: a callback may not set unique_key"},
      {"on_failure", {unique_key: "k", unique_mode: "until_executed"}, "on_failure: a callback may not set unique_key"},
      {"on_complete", {unique_mode: "until_executing"}, "on_complete: a callback may not set unique_mode"},
      {"on_complete", {delay_ms: 1000}, "on_complete: a callback may not set delay_ms (it runs when the batch gets there)"},
      {"on_failure", {run_at_ms: Time.utc.to_unix_ms + 60_000}, "on_failure: a callback may not set run_at_ms (it runs when the batch gets there)"},
    }.each do |kind, extra, message|
      body = {"jobs" => JSON.parse([BatchSpec.member(1)].to_json),
              kind   => JSON::Any.new(JSON.parse(BatchSpec.callback(kind).to_json).as_h.merge(JSON.parse(extra.to_json).as_h))}
      refused = BatchSpec.post("/api/v1/sdk/batches", body, server)
      {refused.status, refused.json["error"]["message"].as_s}.should eq({422, message})
    end
    twins = BatchSpec.post("/api/v1/sdk/batches", {jobs: [BatchSpec.member(1, jid: "same"), BatchSpec.member(2, jid: "same")]}, server)
    twins.status.should eq(422)
    ApiSpec.store.redis.llen(JoobQ::Keys.queue(BatchSpec::QUEUE)).should eq(0)
    ApiSpec.get("/api/v1/sdk/batches/no-such-batch", headers: BatchSpec::HEADERS, on: server).status.should eq(404)
  end

  it "answers 404 for an id that is not a UUID before building any key from it" do
    server = AccessSpec.server
    id = BatchSpec.create(server, [BatchSpec.member(1)])["batch_id"].as_s
    ["#{id}:outcomes", "#{id}:members", "x:outcomes", "*", UUID.random.to_s].each do |probe|
      ApiSpec.get("/api/v1/sdk/batches/#{URI.encode_path_segment(probe)}", headers: BatchSpec::HEADERS, on: server)
        .status.should eq(404)
    end
    BatchSpec.status(server, id)["status"].as_s.should eq("pending")
    # an outcome naming a batch id that is not a UUID counts nothing and builds no key
    server.sdk_gateway.batches.record("#{id}:outcomes", "j", "completed")
    BatchSpec.redis.exists("#{JoobQUI::Api::SdkBatches.key(id)}:outcomes:outcomes").should eq(0)
  end

  it "fires on_failure at the first dead member and on_complete once every member is counted, each once" do
    server = AccessSpec.server
    created = BatchSpec.create(server, [BatchSpec.member(1), BatchSpec.member(2), BatchSpec.member(3)])
    id = created["batch_id"].as_s
    {created["total"].as_i, created["jobs"].as_a.map(&.["status"].as_s)}.should eq({3, %w[enqueued enqueued enqueued]})
    AccessSpec.audit.events.map(&.action).should contain("sdk.batch.create")
    BatchSpec.status(server, id)["status"].as_s.should eq("pending")

    tasks = BatchSpec.poll(server)
    tasks.size.should eq(3)
    BatchSpec.fail(server, tasks[0]).json["status"].as_s.should eq("dead")
    early = BatchSpec.callbacks
    early.keys.should eq(["on_failure"]) # at the first dead member, before the others end
    early["on_failure"][0]["payload"]["batch"].should eq(JSON.parse({id: id, kind: "on_failure", total: 3, succeeded: 0, failed: 1}.to_json))
    early["on_failure"][0]["payload"]["kind"].as_s.should eq("on_failure") # the callback's own payload is kept
    early["on_failure"][0]["jid"].as_s.should eq(JoobQUI::Api::SdkBatches.callback_jid(id, "on_failure"))

    BatchSpec.complete(server, tasks[1]).status.should eq(200)
    BatchSpec.complete(server, tasks[1]).status.should eq(404) # a second complete counts nothing
    BatchSpec.status(server, id)["pending"].as_i.should eq(1)
    # an outcome reported twice (at-least-once delivery) counts once
    server.sdk_gateway.batches.record(id, tasks[1]["id"].as_s, "completed")
    BatchSpec.post("/api/v1/sdk/tasks/ack", {worker_id: "w1", items: [{token: tasks[2]["lease_token"].as_s, outcome: "complete", output: nil}]}, server)
      .json["results"][0]["status"].as_s.should eq("completed")

    done = BatchSpec.callbacks
    done.keys.sort.should eq(%w[on_complete on_failure])
    done.values.map(&.size).should eq([1, 1])
    done["on_complete"][0]["payload"]["batch"]["succeeded"].as_i.should eq(2)
    done["on_complete"][0]["payload"]["batch"]["failed"].as_i.should eq(1)
    status = BatchSpec.status(server, id)
    {status["status"].as_s, status["total"].as_i, status["pending"].as_i, status["succeeded"].as_i, status["failed"].as_i,
     status["description"].as_s, status["finished_at"].as_i64? != nil}.should eq({"complete", 3, 0, 2, 1, "spec batch", true})
    BatchSpec.status(server, id) # a read after the end writes nothing more
    BatchSpec.callbacks.values.map(&.size).should eq([1, 1])
  end

  it "fires on_success and on_complete when no member is dead, and a retry is not an outcome" do
    server = AccessSpec.server
    id = BatchSpec.create(server, [BatchSpec.member(1, max_retries: 2), BatchSpec.member(2)])["batch_id"].as_s
    tasks = BatchSpec.poll(server)
    BatchSpec.fail(server, tasks[0], retryable: true).json["status"].as_s.should eq("retrying")
    BatchSpec.callbacks.should be_empty
    BatchSpec.status(server, id)["pending"].as_i.should eq(2)
    BatchSpec.complete(server, tasks[1])
    BatchSpec.callbacks.should be_empty
    server.sdk_gateway.sweep(Time.utc.to_unix_ms + 10_000) # the retry's backoff has passed
    retried = BatchSpec.poll(server)
    retried.map(&.["id"].as_s).should eq([tasks[0]["id"].as_s])
    BatchSpec.complete(server, retried[0]).status.should eq(200)
    BatchSpec.callbacks.keys.sort.should eq(%w[on_complete on_success])
    BatchSpec.status(server, id)["status"].as_s.should eq("success")
  end

  it "counts a member the lease reaper dead-letters and one that expired before it ran" do
    server = AccessSpec.server
    id = BatchSpec.create(server, [BatchSpec.member(1), BatchSpec.member(2, expires_ms: 1000)])["batch_id"].as_s
    first = BatchSpec.poll(server, max: 1, lease_ttl_ms: 1000)
    first.size.should eq(1)
    server.sdk_gateway.reap_expired_leases(Time.utc.to_unix_ms + 5_000).should eq(1)
    # the second member, still waiting, is past its `expires` (as if its lifetime had passed)
    waiting = JSON.parse(BatchSpec.redis.lindex(JoobQ::Keys.queue(BatchSpec::QUEUE), 0).not_nil!.to_s).as_h
    waiting["expires"] = JSON::Any.new(1_i64)
    BatchSpec.redis.lset(JoobQ::Keys.queue(BatchSpec::QUEUE), 0, waiting.to_json)
    BatchSpec.poll(server).should be_empty # the second member expired: dead-lettered, not handed out
    status = BatchSpec.status(server, id)
    {status["status"].as_s, status["failed"].as_i}.should eq({"complete", 2})
    BatchSpec.callbacks.keys.sort.should eq(%w[on_complete on_failure])
  end

  it "writes the callback's whole job document, with the batch summary and its times from Redis" do
    server = AccessSpec.server
    body = {"jobs"        => JSON.parse([BatchSpec.member(1)].to_json),
            "on_complete" => JSON.parse({queue: BatchSpec::DONE, job_type: "Done", payload: {kind: "on_complete", batch: "mine"},
                                         context: {"trace" => "t1"}, max_retries: 2, expires_ms: 5_000, timeout_ms: 9_000}.to_json)}
    reply = BatchSpec.post("/api/v1/sdk/batches", body, server)
    reply.status.should eq(201)
    id = reply.json["batch_id"].as_s
    before = Time.utc.to_unix_ms
    BatchSpec.complete(server, BatchSpec.poll(server)[0]).status.should eq(200)
    docs = BatchSpec.callbacks["on_complete"]
    docs.size.should eq(1)
    doc = docs[0]
    doc["payload"].should eq(JSON.parse({kind: "on_complete", batch: {id: id, kind: "on_complete", total: 1, succeeded: 1, failed: 0}}.to_json))
    {doc["jid"].as_s, doc["queue"].as_s, doc["type"].as_s, doc["status"].as_s, doc["retries"].as_i, doc["max_retries"].as_i,
     doc["timeout_ms"].as_i, doc["context"]["trace"].as_s, doc["batch_id"]?}.should eq(
      {JoobQUI::Api::SdkBatches.callback_jid(id, "on_complete"), BatchSpec::DONE, "Done", "enqueued", 2, 2, 9_000, "t1", nil})
    enqueued_at = doc["enqueued_at"].as_i64
    (before - 1_000 <= enqueued_at <= Time.utc.to_unix_ms + 1_000).should be_true
    (doc["expires"].as_i64 - enqueued_at).should eq(5_000) # the lifetime counts from when it fires
    # a worker of the callback's queue is handed it like any job
    callback = BatchSpec.poll(server, queue: BatchSpec::DONE)
    callback.map(&.["id"].as_s).should eq([doc["jid"].as_s])
  end

  it "writes each callback exactly once when fibers report the same and distinct members at once" do
    server = AccessSpec.server
    created = BatchSpec.create(server, (1..12).map { |n| BatchSpec.member(n) })
    id = created["batch_id"].as_s
    jids = created["jobs"].as_a.map(&.["jid"].as_s)
    batches = server.sdk_gateway.batches
    done = Channel(Exception?).new
    reports = jids.each_with_index.flat_map { |jid, index| [{jid, index % 4 == 0 ? "dead" : "completed"}] * 3 }.to_a.shuffle
    reports.each do |jid, outcome|
      spawn do
        batches.record(id, jid, outcome)
        done.send(nil)
      rescue ex
        done.send(ex)
      end
    end
    reports.size.times { done.receive.try { |ex| raise ex } }
    found = BatchSpec.callbacks
    found.keys.sort.should eq(%w[on_complete on_failure])
    found.values.map(&.size).should eq([1, 1])
    status = BatchSpec.status(server, id)
    {status["succeeded"].as_i, status["failed"].as_i, status["pending"].as_i}.should eq({9, 3, 0})
    (status["succeeded"].as_i + status["failed"].as_i).should eq(status["total"].as_i)
    found["on_complete"][0]["payload"]["batch"]["succeeded"].as_i.should eq(9)
  end

  it "writes no second callback when an outcome is recorded again after its reply was lost" do
    server = AccessSpec.server
    created = BatchSpec.create(server, [BatchSpec.member(1)], %w[on_complete on_success])
    id = created["batch_id"].as_s
    jid = created["jobs"][0]["jid"].as_s
    batches = server.sdk_gateway.batches
    batches.record(id, jid, "completed") # the reply of this call is "lost": the caller retries
    batches.record(id, jid, "completed")
    BatchSpec.callbacks.transform_values(&.size).should eq({"on_complete" => 1, "on_success" => 1})
    BatchSpec.status(server, id)["succeeded"].as_i.should eq(1)
  end

  it "writes a due callback that is not marked fired on the next call, even when the outcome was counted already" do
    server = AccessSpec.server
    created = BatchSpec.create(server, [BatchSpec.member(1)], %w[on_complete])
    id = created["batch_id"].as_s
    jid = created["jobs"][0]["jid"].as_s
    key = JoobQUI::Api::SdkBatches.key(id)
    # the outcome is counted, the callback not written (a state no call leaves, made by hand)
    BatchSpec.redis.hset(key + ":outcomes", jid, "completed")
    BatchSpec.redis.hincrby(key, "succeeded", 1)
    before = BatchSpec.snapshot(id)
    BatchSpec.status(server, id)["pending"].as_i.should eq(0) # a read writes nothing
    BatchSpec.snapshot(id).should eq(before)
    BatchSpec.callbacks.should be_empty
    server.sdk_gateway.batches.record(id, jid, "completed") # the duplicate still writes what is due
    server.sdk_gateway.batches.record(id, jid, "completed")
    BatchSpec.callbacks.transform_values(&.size).should eq({"on_complete" => 1})
    BatchSpec.status(server, id)["status"].as_s.should eq("success")
  end

  it "passes a callback's payload through unchanged around the batch summary" do
    server = AccessSpec.server
    payload = JSON.parse(%({"a": [], "o": {}, "n": 12345678901234567, "f": 1.5, "s": "é\\"\\\\", "pct": "%d %s"}))
    body = {"jobs"        => JSON.parse([BatchSpec.member(1)].to_json),
            "on_complete" => JSON.parse({queue: BatchSpec::DONE, job_type: "Done", payload: payload}.to_json)}
    reply = BatchSpec.post("/api/v1/sdk/batches", body, server)
    reply.status.should eq(201)
    BatchSpec.complete(server, BatchSpec.poll(server)[0]).status.should eq(200)
    got = BatchSpec.callbacks["on_complete"][0]["payload"].as_h.reject("batch")
    got.should eq(payload.as_h)
  end

  it "refuses a callback whose queue names another kind of Redis key, and never marks one it could not write" do
    server = AccessSpec.server
    BatchSpec.redis.hset(JoobQ::Keys.queue("batch-spec-hash"), "x", "1")
    body = {"jobs"        => JSON.parse([BatchSpec.member(1)].to_json),
            "on_complete" => JSON.parse({queue: "batch-spec-hash", job_type: "Done", payload: {} of String => String}.to_json)}
    BatchSpec.post("/api/v1/sdk/batches", body, server).status.should eq(422)
    # the queue turns into another kind of key after the batch was made: the member still counts, the callback is not
    # marked fired, and it is written once the queue can take it
    created = BatchSpec.create(server, [BatchSpec.member(1)], %w[on_complete])
    id = created["batch_id"].as_s
    jid = created["jobs"][0]["jid"].as_s
    key = JoobQUI::Api::SdkBatches.key(id)
    BatchSpec.redis.del(JoobQ::Keys.queue(BatchSpec::DONE))
    BatchSpec.redis.hset(JoobQ::Keys.queue(BatchSpec::DONE), "x", "1")
    server.sdk_gateway.batches.record(id, jid, "completed")
    BatchSpec.redis.hget(key, "fired:on_complete").should be_nil
    BatchSpec.status(server, id)["succeeded"].as_i.should eq(1)
    BatchSpec.redis.del(JoobQ::Keys.queue(BatchSpec::DONE))
    server.sdk_gateway.batches.record(id, jid, "completed")
    BatchSpec.callbacks.transform_values(&.size).should eq({"on_complete" => 1})
  ensure
    BatchSpec.redis.del(JoobQ::Keys.queue("batch-spec-hash"))
  end

  it "counts an outcome of a jid that is not a member nowhere" do
    server = AccessSpec.server
    id = BatchSpec.create(server, [BatchSpec.member(1)])["batch_id"].as_s
    server.sdk_gateway.batches.record(id, "not-a-member", "dead")
    status = BatchSpec.status(server, id)
    {status["failed"].as_i, status["pending"].as_i}.should eq({0, 1})
    BatchSpec.callbacks.should be_empty
  end

  it "keeps the record at least 30 days, and past the latest time a member can end" do
    server = AccessSpec.server
    short = BatchSpec.create(server, [BatchSpec.member(1)])["batch_id"].as_s
    day = 86_400_000_i64
    key = JoobQUI::Api::SdkBatches.key(short)
    BatchSpec.redis.pttl(key).should be_close(day * 30, day)
    BatchSpec.redis.pttl(key + ":members").should be_close(day * 30, day)
    late = BatchSpec.create(server, [BatchSpec.member(1, run_at_ms: Time.utc.to_unix_ms + day * 60, expires_ms: day * 10)])
    late["jobs"][0]["status"].as_s.should eq("scheduled")
    BatchSpec.redis.pttl(JoobQUI::Api::SdkBatches.key(late["batch_id"].as_s)).should be_close(day * 77, day) # 60 + 10 + 7
  end

  it "still counts members and fires callbacks when the licence lapses after the batch was created" do
    server = AccessSpec.server
    id = BatchSpec.create(server, [BatchSpec.member(1)], %w[on_complete])["batch_id"].as_s
    ProLicense.without do
      BatchSpec.complete(server, BatchSpec.poll(server)[0]).status.should eq(200)
      ApiSpec.get("/api/v1/sdk/batches/#{id}", headers: BatchSpec::HEADERS, on: server).status.should eq(402)
    end
    BatchSpec.callbacks["on_complete"].size.should eq(1)
    BatchSpec.status(server, id)["status"].as_s.should eq("success")
  end

  it "names the batch in its audit row" do
    server = AccessSpec.server
    id = BatchSpec.create(server, [BatchSpec.member(1)])["batch_id"].as_s
    event = AccessSpec.audit.events.find! { |e| e.action == "sdk.batch.create" }
    event.target.should eq("batch #{id}")
  end
end
