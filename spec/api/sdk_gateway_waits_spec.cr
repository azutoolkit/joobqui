require "./workflow_support"

# The gateway's lease expiry and delayed jobs (templates/sdks/CONTRACT.md).
module SdkWaitsSpec
  HEADERS = {"Authorization" => "Bearer #{ApiSpec::TOKEN}"}

  def self.post(path : String, body) : ApiSpec::Reply
    ApiSpec.post(path, body, headers: HEADERS, on: AccessSpec.api)
  end

  def self.gateway : JoobQUI::Api::Resources::SdkGateway
    AccessSpec.api.sdk_gateway
  end

  def self.poll(queue : String = "sdk-waits", ttl : Int32 = 30_000) : Array(JSON::Any)
    reply = post("/api/v1/sdk/tasks/poll", {worker_id: "w-waits", task_queues: [queue], max_tasks: 5, lease_ttl_ms: ttl})
    reply.status.should eq(200)
    reply.json["tasks"].as_a
  end

  def self.now : Int64
    Time.utc.to_unix_ms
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
