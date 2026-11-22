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
    ApiSpec.store.redis.hset(JoobQ::Keys.stat("processed"), "default", "42")
    ApiSpec.store.redis.hset(JoobQ::Keys.stat("processed"), "mailers", "oops")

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

  it "reports headline numbers and a throughput series; latency is empty while no job has run" do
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

  it "reads the job run-time histogram the workers keep and reports it in milliseconds" do
    ApiSpec.store.redis.hset(JoobQ::Latency::KEY, "default|#{JoobQ::Latency.bucket(0.2)}", 10)
    sampler = JoobQUI::Api::Telemetry::LatencySampler.new(-> { JoobQ::Latency.read(ApiSpec.store.redis) })

    sampler.tick
    ApiSpec.store.redis.hincrby(JoobQ::Latency::KEY, "default|#{JoobQ::Latency.bucket(0.2)}", 90)
    sampler.tick

    sampler.latest.not_nil![2].should be_close(200.0, 40.0)
  end

  it "filters the latency series and the headline number by queue, and lists the queues" do
    redis = ApiSpec.store.redis
    redis.hset(JoobQ::Latency::KEY, "fast|#{JoobQ::Latency.bucket(0.01)}", 1)
    redis.hset(JoobQ::Latency::KEY, "slow|#{JoobQ::Latency.bucket(3.0)}", 1)
    ApiSpec.server.latency.tick
    redis.hincrby(JoobQ::Latency::KEY, "fast|#{JoobQ::Latency.bucket(0.01)}", 50)
    redis.hincrby(JoobQ::Latency::KEY, "slow|#{JoobQ::Latency.bucket(3.0)}", 50)
    ApiSpec.server.latency.tick

    slow = ApiSpec.get("/api/v1/telemetry/summary?window=15m&queue=slow")
    slow["queue"].as_s.should eq("slow")
    slow["queues"].as_a.map(&.as_s).should eq(["fast", "slow"])
    slow["latency"]["p50"][0]["v"].as_f.should be_close(3000.0, 600.0)
    slow["kpis"]["p99_ms"].as_i.should be_close(3000, 600)

    fast = ApiSpec.get("/api/v1/telemetry/summary?window=15m&queue=fast")
    fast["latency"]["p99"][0]["v"].as_f.should be_close(10.0, 3.0)

    all = ApiSpec.get("/api/v1/telemetry/summary?window=15m")
    all["queue"]?.try(&.raw).should be_nil
    all["queues"].as_a.size.should eq(2)

    ApiSpec.get("/api/v1/telemetry/summary?queue=nope")["latency"]["p99"].as_a.should be_empty
    ApiSpec.get("/api/v1/telemetry/summary?queue=")["queue"]?.try(&.raw).should be_nil
  end

  it "puts the per-queue percentiles in the live tick" do
    redis = ApiSpec.store.redis
    redis.hset(JoobQ::Latency::KEY, "fast|#{JoobQ::Latency.bucket(0.01)}", 1)
    redis.hset(JoobQ::Latency::KEY, "slow|#{JoobQ::Latency.bucket(3.0)}", 1)
    ApiSpec.server.latency.tick
    redis.hincrby(JoobQ::Latency::KEY, "fast|#{JoobQ::Latency.bucket(0.01)}", 50)
    redis.hincrby(JoobQ::Latency::KEY, "slow|#{JoobQ::Latency.bucket(3.0)}", 50)
    ApiSpec.server.latency.tick

    tick = JSON.parse(ApiSpec.server.tick_payload)

    tick["latency_by_queue"]["slow"]["p50"].as_f.should be_close(3000.0, 600.0)
    tick["latency_by_queue"]["fast"]["p99"].as_f.should be_close(10.0, 3.0)
    tick["latency"]["p99"].as_f.should be > 0 # all queues together, as before
  end

  it "serves them with the headline number once the server has sampled" do
    ApiSpec.store.redis.hset(JoobQ::Latency::KEY, "default|#{JoobQ::Latency.bucket(0.2)}", 5)
    ApiSpec.server.latency.tick
    ApiSpec.store.redis.hincrby(JoobQ::Latency::KEY, "default|#{JoobQ::Latency.bucket(0.2)}", 20)
    ApiSpec.server.latency.tick

    reply = ApiSpec.get("/api/v1/telemetry/summary?window=15m")

    reply["latency"]["p99"].as_a.size.should eq(1)
    reply["latency"]["p99"][0]["v"].as_f.should be_close(200.0, 40.0)
    reply["kpis"]["p99_ms"].as_i.should be_close(200, 40)
  end

  it "defaults the window and rejects an unknown one" do
    ApiSpec.get("/api/v1/telemetry/summary")["window"].as_s.should eq("15m")
    ApiSpec.get("/api/v1/telemetry/summary?window=3d").status.should eq(422)
  end
end

describe JoobQUI::Api::Telemetry::LatencySampler do
  # A histogram with `n` jobs that took `seconds`, added to what is there.
  add = ->(hist : Array(Int64), seconds : Float64, n : Int64) { hist[JoobQ::Latency.bucket(seconds)] += n }
  blank = -> { Array(Int64).new(JoobQ::Latency::BUCKET_COUNT, 0_i64) }

  it "reports the percentiles of what ran between two readings, not of everything since the start" do
    now = 0_i64
    hist = blank.call
    add.call(hist, 30.0, 1000_i64) # old and slow: must not count
    sampler = JoobQUI::Api::Telemetry::LatencySampler.new(-> { {"q" => hist.dup} }, -> { now })
    sampler.tick
    now += 5_000
    add.call(hist, 0.010, 90_i64)
    add.call(hist, 1.0, 9_i64)
    add.call(hist, 20.0, 1_i64)
    sampler.tick

    p50, p95, p99 = sampler.latest.not_nil!
    p50.should be_close(10.0, 3.0)
    p95.should be_close(1000.0, 200.0)
    p99.should be_close(1000.0, 200.0) # rank 99 of 100 is still a 1 s job
  end

  it "adds the queues together" do
    now = 0_i64
    a, b = blank.call, blank.call
    sampler = JoobQUI::Api::Telemetry::LatencySampler.new(-> { {"a" => a.dup, "b" => b.dup} }, -> { now })
    sampler.tick
    now += 5_000
    add.call(a, 0.010, 50_i64)
    add.call(b, 2.0, 50_i64)
    sampler.tick

    p50, _, p99 = sampler.latest.not_nil!
    p50.should be_close(10.0, 3.0)
    p99.should be_close(2000.0, 400.0)
  end

  describe "one queue" do
    it "reports the percentiles of that queue alone, and of all queues together without a filter" do
      now = 0_i64
      fast, slow = blank.call, blank.call
      sampler = JoobQUI::Api::Telemetry::LatencySampler.new(-> { {"fast" => fast.dup, "slow" => slow.dup} }, -> { now })
      sampler.tick
      now += 5_000
      add.call(fast, 0.010, 99_i64)
      add.call(slow, 5.0, 1_i64)
      sampler.tick

      sampler.latest("fast").not_nil![2].should be_close(10.0, 3.0)
      sampler.latest("slow").not_nil![0].should be_close(5000.0, 1000.0)
      sampler.latest.not_nil![2].should be_close(10.0, 3.0) # rank 99 of 100 is still fast
      sampler.series("15m", "slow").p50.first.v.should be_close(5000.0, 1000.0)
      sampler.series("15m").p50.size.should eq(1)
      sampler.queues.should eq(["fast", "slow"])
    end

    it "gives the newest percentiles of every queue that ran a job in the last minute" do
      now = 0_i64
      fast, slow, idle = blank.call, blank.call, blank.call
      sampler = JoobQUI::Api::Telemetry::LatencySampler.new(-> { {"fast" => fast.dup, "slow" => slow.dup, "idle" => idle.dup} }, -> { now })
      sampler.latest_by_queue.should be_empty # nothing sampled yet
      sampler.tick
      now += 5_000
      add.call(fast, 0.010, 99_i64)
      add.call(slow, 5.0, 1_i64)
      sampler.tick

      by_queue = sampler.latest_by_queue
      by_queue.keys.sort!.should eq(["fast", "slow"]) # an idle queue is left out
      by_queue["fast"][2].should be_close(10.0, 3.0)
      by_queue["slow"][0].should be_close(5000.0, 1000.0)
      by_queue["fast"].should eq(sampler.latest("fast").not_nil!)
      by_queue["slow"].should eq(sampler.latest("slow").not_nil!)

      now += 70_000 # more than a minute with nothing running: the numbers expire
      sampler.tick
      sampler.latest_by_queue.should be_empty
    end

    it "counts queues past the limit together as (other), in the live numbers too" do
      now = 0_i64
      limit = JoobQUI::Api::Telemetry::LatencySampler::MAX_QUEUES
      hists = (1..limit + 3).to_h { |i| {"q#{i.to_s.rjust(2, '0')}", blank.call} }
      sampler = JoobQUI::Api::Telemetry::LatencySampler.new(-> { hists.transform_values(&.dup) }, -> { now })
      sampler.tick
      now += 5_000
      hists.each_value { |h| add.call(h, 0.010, 5_i64) }
      sampler.tick

      by_queue = sampler.latest_by_queue
      by_queue.size.should eq(limit + 1)
      by_queue[JoobQUI::Api::Telemetry::LatencySampler::OTHER][2].should be_close(10.0, 3.0)
    end

    it "leaves out a queue that last ran more than a minute ago" do
      now = 0_i64
      old, recent = blank.call, blank.call
      sampler = JoobQUI::Api::Telemetry::LatencySampler.new(-> { {"old" => old.dup, "recent" => recent.dup} }, -> { now })
      sampler.tick
      now += 5_000
      add.call(old, 0.010, 5_i64)
      sampler.tick
      now += 65_000
      add.call(recent, 0.010, 5_i64)
      sampler.tick

      sampler.latest_by_queue.keys.should eq(["recent"])
      sampler.latest("old").should be_nil
    end

    it "has no data for a queue that ran nothing or does not exist, and leaves a gap where it was idle" do
      now = 0_i64
      busy, idle = blank.call, blank.call
      sampler = JoobQUI::Api::Telemetry::LatencySampler.new(-> { {"busy" => busy.dup, "idle" => idle.dup} }, -> { now })
      sampler.tick
      now += 5_000
      add.call(busy, 0.5, 3_i64)
      sampler.tick

      sampler.latest("idle").should be_nil
      sampler.latest("nope").should be_nil
      sampler.series("15m", "idle").p99.should be_empty
      sampler.series("15m", "nope").p99.should be_empty
      sampler.series("15m", "busy").p99.size.should eq(1)
    end

    it "lists only queues that ran jobs, keeps the first 20 apart and counts the rest together" do
      now = 0_i64
      hists = (1..25).to_h { |i| {"q#{i.to_s.rjust(2, '0')}", blank.call} }
      sampler = JoobQUI::Api::Telemetry::LatencySampler.new(-> { hists.transform_values(&.dup) }, -> { now })
      sampler.queues.should be_empty
      sampler.tick
      now += 5_000
      hists.each_value { |h| add.call(h, 0.010, 4_i64) }
      hists["q03"] = blank.call.tap { |h| add.call(h, 0.010, 0_i64) } # a queue that stays idle is not listed
      sampler.tick

      sampler.queues.size.should eq(JoobQUI::Api::Telemetry::LatencySampler::MAX_QUEUES + 1)
      sampler.queues.should contain(JoobQUI::Api::Telemetry::LatencySampler::OTHER)
      sampler.queues.should_not contain("q03")
      sampler.series("15m", JoobQUI::Api::Telemetry::LatencySampler::OTHER).p50.size.should eq(1)
      sampler.latest.not_nil![0].should be_close(10.0, 3.0) # the all-queue number includes the folded ones
      sampler.clear
      sampler.queues.should be_empty
    end

    it "keeps each queue's own distribution when long windows merge, and resets one queue on its own" do
      now = 0_i64
      a, b = blank.call, blank.call
      add.call(b, 0.010, 1000_i64)
      sampler = JoobQUI::Api::Telemetry::LatencySampler.new(-> { {"a" => a.dup, "b" => b.dup} }, -> { now })
      sampler.tick
      60.times do |i|
        now += 5_000
        add.call(a, 0.010, 10_i64)
        if i == 30 # only b is reset: fewer than before
          b = blank.call
          add.call(b, 2.0, 4_i64)
        end
        sampler.tick
      end

      sampler.series("24h", "a").p50.first.v.should be_close(10.0, 3.0)
      sampler.series("24h", "b").p50.first.v.should be_close(2000.0, 400.0) # b only ever ran 4 slow jobs since its reset
    end
  end

  it "has nothing to say while no job ran, and leaves a gap rather than a zero" do
    now = 0_i64
    hist = blank.call
    sampler = JoobQUI::Api::Telemetry::LatencySampler.new(-> { {"q" => hist.dup} }, -> { now })
    sampler.tick
    now += 5_000
    sampler.tick
    sampler.latest.should be_nil
    sampler.series("15m").p99.should be_empty

    add.call(hist, 0.5, 4_i64)
    now += 5_000
    sampler.tick
    now += 5_000
    sampler.tick # quiet again

    sampler.series("15m").p99.size.should eq(1)
  end

  it "survives a counter that went down (Redis was emptied)" do
    now = 0_i64
    hist = blank.call
    add.call(hist, 0.010, 1000_i64)
    sampler = JoobQUI::Api::Telemetry::LatencySampler.new(-> { {"q" => hist.dup} }, -> { now })
    sampler.tick
    now += 5_000
    hist = blank.call
    add.call(hist, 0.010, 7_i64) # fewer than before, in the same bucket: a reset, not a negative interval
    sampler.tick

    sampler.latest.not_nil![0].should be_close(10.0, 3.0)
  end

  it "merges distributions for long windows instead of averaging percentiles" do
    now = 0_i64
    hist = blank.call
    sampler = JoobQUI::Api::Telemetry::LatencySampler.new(-> { {"q" => hist.dup} }, -> { now })
    sampler.tick
    # Minute 1: 1008 fast jobs. Minutes 2 to 5: 12 slow jobs each. Over the five minutes the median job is
    # fast; the average of the five per-minute medians would be about 800 ms.
    60.times do |i|
      now += 5_000
      i < 12 ? add.call(hist, 0.010, 84_i64) : add.call(hist, 1.0, 1_i64)
      sampler.tick
    end

    sampler.series("1h").p50.map(&.v.round).first.should be_close(10.0, 3.0)
    sampler.series("1h").p50.size.should eq(5)
    sampler.series("24h").p50.size.should eq(1) # five minutes merged into one point
    sampler.series("24h").p50.first.v.should be_close(10.0, 3.0)
  end

  it "does not turn the other queues' history into an interval when one queue disappears" do
    now = 0_i64
    a, b = blank.call, blank.call
    add.call(a, 0.010, 100_000_i64)
    add.call(b, 0.010, 50_i64)
    add.call(b, 5.0, 5_i64)
    readings = [{"a" => a.dup, "b" => b.dup}, {"a" => a.dup}]
    sampler = JoobQUI::Api::Telemetry::LatencySampler.new(-> { readings.shift }, -> { now })
    sampler.tick
    now += 5_000
    sampler.tick # "b" is gone and "a" ran nothing

    sampler.latest.should be_nil
    sampler.series("15m").p99.should be_empty
  end

  it "counts a queue that appears between readings from zero" do
    now = 0_i64
    a, b = blank.call, blank.call
    add.call(b, 0.010, 40_i64)
    readings = [{"a" => a.dup}, {"a" => a.dup, "b" => b.dup}]
    sampler = JoobQUI::Api::Telemetry::LatencySampler.new(-> { readings.shift }, -> { now })
    sampler.tick
    now += 5_000
    sampler.tick

    sampler.latest.not_nil![0].should be_close(10.0, 3.0)
  end

  it "ages out when sampling stops instead of showing old numbers as current" do
    now = 0_i64
    hist = blank.call
    sampler = JoobQUI::Api::Telemetry::LatencySampler.new(-> { {"q" => hist.dup} }, -> { now })
    sampler.tick
    now += 5_000
    add.call(hist, 0.5, 10_i64)
    sampler.tick
    sampler.latest.should_not be_nil

    now += 120_000 # two minutes with no samples

    sampler.latest.should be_nil
    sampler.series("1m").p99.should be_empty
  end

  it "rejects an unknown window" do
    sampler = JoobQUI::Api::Telemetry::LatencySampler.new(-> { {} of String => Array(Int64) })

    expect_raises(JoobQUI::Api::Invalid) { sampler.series("2h") }
  end
end
