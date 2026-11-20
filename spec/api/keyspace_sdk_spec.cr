require "./workflow_support"

# The joobq:v1 keyspace (`JoobQ::Keys`) as the SDK gateway writes it: a job goes to its queue's v1 list (or the v1
# delayed set) with the stored format version, a poll claims from the v1 list only, and the counters are the v1 ones.
private alias Sdk = JoobQUI::Api::Endpoints::Sdk
private alias Gateway = JoobQUI::Api::Resources::SdkGateway

private def new_gateway : Gateway
  workflows = JoobQPro::Workflows::Store.new(ApiSpec.store.redis)
  Gateway.new(ApiSpec.store, workflows, JoobQPro::Workflows::Client.new(workflows))
end

private def enqueue_http(**fields) : JSON::Any
  reply = ApiSpec.post("/api/v1/sdk/jobs", fields, headers: ApiSpec::HEADER, on: AccessSpec.api)
  reply.status.should eq(201)
  reply.json
end

private def redis
  ApiSpec.store.redis
end

private def poll(gateway : Gateway, queue : String) : Array(JoobQUI::Api::Views::SdkLeasedTask)
  gateway.poll_tasks(Sdk::PollTasksRequest.new(worker_id: "w1", task_queues: [queue], max_tasks: 5)).tasks
end

describe "the joobq:v1 keyspace" do
  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    AccessSpec.reset
  end

  it "writes an SDK job to its queue's v1 list with the format version, and nothing under the bare name" do
    enqueue_http(queue: "ks-ready", job_type: "T", payload: {a: 1})

    redis.llen(JoobQ::Keys.queue("ks-ready")).should eq(1)
    redis.exists("ks-ready").should eq(0)
    doc = JSON.parse(redis.lindex(JoobQ::Keys.queue("ks-ready"), 0).not_nil!)
    doc["v"].as_i.should eq(JoobQ::Job::FORMAT_VERSION)
    doc["queue"].as_s.should eq("ks-ready") # the job still names its queue, not the list
  end

  it "writes a delayed SDK job to the v1 delayed set with the format version" do
    enqueue_http(queue: "ks-later", job_type: "T", payload: {a: 1}, delay_ms: 60_000)

    redis.zcard(JoobQ::Keys::DELAYED_JOBS).should eq(1)
    JSON.parse(redis.zrange(JoobQ::Keys::DELAYED_JOBS, 0, -1).first.to_s)["v"].as_i.should eq(JoobQ::Job::FORMAT_VERSION)
    redis.exists("joobq:delayed_jobs").should eq(0)
  end

  it "polls the v1 list of a queue and never the bare 0.7 list" do
    redis.rpush("ks-poll", {jid: "bare", queue: "ks-poll", type: "T", status: "Enqueued", retries: 0, max_retries: 0}.to_json)
    gateway = new_gateway
    poll(gateway, "ks-poll").should be_empty
    redis.llen("ks-poll").should eq(1) # left where it is, for `JoobQ.migrate_keyspace!`

    redis.rpush(JoobQ::Keys.queue("ks-poll"), {jid: "v1", queue: "ks-poll", type: "T", status: "Enqueued", retries: 0, max_retries: 0}.to_json)
    tasks = poll(gateway, "ks-poll")
    tasks.map(&.id).should eq(["v1"])
    tasks.first.queue.should eq("ks-poll") # the lease names the queue, not its list
    redis.llen(Gateway::PROCESSING_PREFIX + "ks-poll").should eq(1)
  end

  it "counts a completed task in the v1 processed counter, under the queue's name" do
    enqueue_http(queue: "ks-done", job_type: "T", payload: {a: 1})
    gateway = new_gateway
    token = poll(gateway, "ks-done").first.lease_token
    gateway.complete_task(token, Sdk::CompleteTaskRequest.new(worker_id: "w1", output: JSON::Any.new(nil)))

    redis.hget(JoobQ::Keys.stat("processed"), "ks-done").should eq("1")
    redis.exists("joobq:stats:processed").should eq(0)
  end

  it "puts a job whose lease expired back on its v1 list" do
    enqueue_http(queue: "ks-lease", job_type: "T", payload: {a: 1}, max_retries: 2)
    gateway = new_gateway
    poll(gateway, "ks-lease").size.should eq(1)

    gateway.reap_expired_leases(Time.utc.to_unix_ms + 120_000).should eq(1)
    redis.llen(JoobQ::Keys.queue("ks-lease")).should eq(1)
    redis.exists("ks-lease").should eq(0)
  end
end
