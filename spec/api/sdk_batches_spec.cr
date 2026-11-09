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
    ApiSpec.store.redis.lrange(DONE, 0, -1).each do |raw|
      doc = JSON.parse(raw.to_s)
      found[doc["payload"]["batch"]["kind"].as_s] << doc
    end
    found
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
    ApiSpec.store.redis.llen(BatchSpec::QUEUE).should eq(0)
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
    sealed = BatchSpec.post("/api/v1/sdk/batches", {jobs:        [BatchSpec.member(1)],
                                                    on_complete: {queue: "batch-done", job_type: "Done", encrypt_fields: ["x"]}}, server)
    {sealed.status, sealed.json["error"]["message"].as_s}.should eq({422, "on_complete: a callback may not set encrypt_fields"})
    twins = BatchSpec.post("/api/v1/sdk/batches", {jobs: [BatchSpec.member(1, jid: "same"), BatchSpec.member(2, jid: "same")]}, server)
    twins.status.should eq(422)
    ApiSpec.store.redis.llen(BatchSpec::QUEUE).should eq(0)
    ApiSpec.get("/api/v1/sdk/batches/no-such-batch", headers: BatchSpec::HEADERS, on: server).status.should eq(404)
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
    sleep 1100.milliseconds
    server.sdk_gateway.reap_expired_leases.should eq(1)
    BatchSpec.poll(server).should be_empty # the second member expired: dead-lettered, not handed out
    status = BatchSpec.status(server, id)
    {status["status"].as_s, status["failed"].as_i}.should eq({"complete", 2})
    BatchSpec.callbacks.keys.sort.should eq(%w[on_complete on_failure])
  end

  it "writes a callback that could not be written at the next read of the batch" do
    server = AccessSpec.server
    id = BatchSpec.create(server, [BatchSpec.member(1)], %w[on_complete])["batch_id"].as_s
    key = JoobQUI::Api::SdkBatches.key(id)
    good = ApiSpec.store.redis.hget(key, "cb:on_complete").not_nil!
    ApiSpec.store.redis.hset(key, "cb:on_complete", "{not json") # the write fails
    BatchSpec.complete(server, BatchSpec.poll(server)[0]).status.should eq(200)
    BatchSpec.callbacks.should be_empty
    ApiSpec.store.redis.hget(key, "fired:on_complete").should be_nil # not marked fired
    ApiSpec.store.redis.hset(key, "cb:on_complete", good)
    BatchSpec.status(server, id)["status"].as_s.should eq("success")
    BatchSpec.callbacks["on_complete"].size.should eq(1)
    BatchSpec.status(server, id)
    BatchSpec.callbacks["on_complete"].size.should eq(1)
  end
end
