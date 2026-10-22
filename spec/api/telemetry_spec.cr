require "./support"

describe JoobQUI::Api::Telemetry::Sampler do
  it "turns cumulative counters into per-queue and total rates" do
    now = 1_000_000_i64
    counts = {"default" => 100_i64, "mailers" => 10_i64}
    sampler = JoobQUI::Api::Telemetry::Sampler.new(-> { counts }, -> { now })

    sampler.tick
    now += 5_000
    counts = {"default" => 150_i64, "mailers" => 15_i64}
    sampler.tick

    sampler.rate("default").should eq(10.0)
    sampler.rate("mailers").should eq(1.0)
    sampler.rate("unknown").should eq(0.0)
    sampler.total_rate.should eq(11.0)
  end

  it "reads JoobQ's cumulative counters from Redis" do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    ApiSpec.reset
    ApiSpec.store.redis.hset("joobq:stats:processed", "default", "42")
    ApiSpec.store.redis.hset("joobq:stats:processed", "mailers", "oops")

    JoobQUI::Api::Server.processed(ApiSpec.store.redis).should eq({"default" => 42_i64, "mailers" => 0_i64})
    ApiSpec.reset
    JoobQUI::Api::Server.processed(ApiSpec.store.redis).should be_empty
  end

  it "counts a queue that first shows up after the first reading from zero" do
    now = 0_i64
    counts = {} of String => Int64
    sampler = JoobQUI::Api::Telemetry::Sampler.new(-> { counts }, -> { now })
    sampler.tick
    now += 5_000
    counts = {"wf_activities" => 10_i64}
    sampler.tick

    sampler.rate("wf_activities").should eq(2.0)
  end

  it "forgets a queue that disappears, so its last rate does not linger" do
    now = 0_i64
    counts = {"gone" => 10_i64, "stays" => 10_i64}
    sampler = JoobQUI::Api::Telemetry::Sampler.new(-> { counts }, -> { now })
    sampler.tick
    now += 5_000
    counts = {"gone" => 60_i64, "stays" => 20_i64}
    sampler.tick
    sampler.total_rate.should eq(12.0)

    now += 5_000
    counts = {"stays" => 30_i64}
    sampler.tick

    sampler.total_rate.should eq(2.0)
    sampler.rate("gone").should eq(0.0)
  end

  it "never reports a negative rate when counters reset" do
    now = 0_i64
    counts = {"q" => 500_i64}
    sampler = JoobQUI::Api::Telemetry::Sampler.new(-> { counts }, -> { now })
    sampler.tick
    now += 5_000
    counts = {"q" => 3_i64}
    sampler.tick

    sampler.rate("q").should eq(0.0)
  end

  it "keeps fine points for short windows and one point per minute for long ones" do
    now = 0_i64
    sampler = JoobQUI::Api::Telemetry::Sampler.new(-> { {"q" => now // 100} of String => Int64 }, -> { now })
    (0..36).each do # three minutes of 5 s samples
      sampler.tick
      now += 5_000
    end

    sampler.series("1m").size.should be <= 13
    sampler.series("15m").size.should eq(36)
    sampler.series("1h").size.should eq(3)
    sampler.series("24h").size.should eq(1) # five coarse points merge into one
    expect_raises(JoobQUI::Api::Invalid) { sampler.series("2h") }
  end
end

describe "telemetry API" do
  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    ApiSpec.reset
  end

  it "reports headline numbers, a throughput series, and says latency is not collected" do
    ApiSpec.store.move_to_dead_letter(ApiSpecJob.new, "default")
    JoobQ::WorkerRegistry.new(ApiSpec.store, "node-a:1").beat

    reply = ApiSpec.get("/api/v1/telemetry/summary?window=15m")

    reply.status.should eq(200)
    reply["window"].as_s.should eq("15m")
    reply["kpis"]["dlq_count"].as_i.should eq(1)
    reply["kpis"]["worker_nodes"].as_i.should eq(1)
    reply["kpis"]["p99_ms"].raw.should be_nil
    %w[active_workflows throughput_per_sec failed_workflows].each { |k| reply["kpis"][k]?.should_not be_nil }
    reply["throughput"].as_a.should be_a(Array(JSON::Any))
    reply["latency"]["p99"].as_a.should be_empty
  end

  it "defaults the window and rejects an unknown one" do
    ApiSpec.get("/api/v1/telemetry/summary")["window"].as_s.should eq("15m")
    ApiSpec.get("/api/v1/telemetry/summary?window=3d").status.should eq(422)
  end
end
