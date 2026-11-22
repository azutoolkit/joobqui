require "./support"

# The joobq:v1 keyspace (`JoobQ::Keys`) as the console reads it: the job browser, the queue list and the counters read
# the v1 keys only, so a Redis that holds just the 0.7 keys (bare queue lists and the unversioned `joobq:` keys) reads
# as empty until `JoobQ.migrate_keyspace!` has moved them.
private def redis
  ApiSpec.store.redis
end

# What a 0.7 Redis holds for one queue: its jobs under the bare name, and the unversioned `joobq:` keys.
private def seed_old_keyspace(queue : String) : Nil
  job = {jid: "old-#{queue}", queue: queue, type: "T", status: "Enqueued", retries: 0, max_retries: 0}.to_json
  redis.rpush(queue, job)
  redis.lpush("joobq:processing:#{queue}", job)
  redis.lpush("joobq:processing:#{queue}:host-1:42", job)
  redis.zadd("joobq:delayed_jobs", Time.utc.to_unix_ms + 60_000, job)
  redis.zadd("joobq:dead_letter", Time.utc.to_unix_ms, job)
  redis.hset("joobq:stats:processed", queue, "7")
end

describe "the joobq:v1 keyspace in the job browser" do
  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    ApiSpec.reset
  end

  it "does not read a Redis that holds only the 0.7 keys" do
    seed_old_keyspace("default")

    {"waiting" => "&queue=default", "processing" => "&queue=default", "delayed" => "", "retrying" => ""}.each do |state, extra|
      reply = ApiSpec.get("/api/v1/jobs?state=#{state}#{extra}")
      reply.status.should eq(200)
      reply["items"].as_a.should be_empty
    end
    ApiSpec.get("/api/v1/jobs?state=waiting&queue=default")["total"].as_i.should eq(0)
    ApiSpec.get("/api/v1/jobs/old-default").status.should eq(404)
    ApiSpec.get("/api/v1/dlq")["items"].as_a.should be_empty

    queue = ApiSpec.get("/api/v1/queues")["items"].as_a.find { |q| q["name"].as_s == "default" }
    queue.should_not be_nil # the queue is listed (the spec server knows "default"), with nothing waiting or processing
    queue.not_nil!["size"].as_i.should eq(0)
    queue.not_nil!["processing"].as_i.should eq(0)
    JoobQUI::Api::ObservedQueues.new(JoobQUI::Api::StaticQueues.new({} of String => Int32), redis, -> { [] of JoobQ::WorkerInfo })
      .names.should be_empty
    JoobQUI::Api::Server.processed(redis).should be_empty
  end

  it "reads the same keys once they are in the v1 keyspace" do
    job = {jid: "new-1", queue: "default", type: "T", status: "Enqueued", retries: 0, max_retries: 0, v: 1}.to_json
    redis.rpush(JoobQ::Keys.queue("default"), job)
    redis.lpush(JoobQ::Keys.processing("default", "host-1:42"), job.sub("new-1", "new-2"))
    redis.hset(JoobQ::Keys.stat("processed"), "default", "7")

    ApiSpec.get("/api/v1/jobs?state=waiting&queue=default")["items"].as_a.map { |i| i["jid"].as_s }.should eq(["new-1"])
    ApiSpec.get("/api/v1/jobs?state=processing&queue=default")["items"].as_a.map { |i| i["jid"].as_s }.should eq(["new-2"])
    JoobQUI::Api::Server.processed(redis).should eq({"default" => 7_i64})
  end
end
