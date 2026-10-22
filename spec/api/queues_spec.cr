require "./support"

describe "queues API" do
  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    ApiSpec.reset
  end

  it "lists configured queues in the contract's shape, with nulls present" do
    ApiSpec.store.enqueue(ApiSpecJob.new("default"))
    ApiSpec.store.enqueue(ApiSpecJob.new("default"))

    reply = ApiSpec.get("/api/v1/queues")

    reply.status.should eq(200)
    items = reply["items"].as_a
    items.map { |q| q["name"].as_s }.should eq(["default", "mailers"])
    default = items.first
    default["size"].as_i.should eq(2)
    default["paused"].as_bool.should be_false
    default["concurrency"].as_i.should eq(4) # configured
    default["throttle"].raw.should be_nil
    %w[processing dead workers_total workers_running throughput].each { |key| default[key]?.should_not be_nil }
  end

  it "pauses and resumes, and reports it" do
    ApiSpec.post("/api/v1/queues/mailers/pause").status.should eq(204)
    ApiSpec.store.paused?("mailers").should be_true
    ApiSpec.get("/api/v1/queues")["items"].as_a.find! { |q| q["name"] == "mailers" }["paused"].as_bool.should be_true

    ApiSpec.post("/api/v1/queues/mailers/resume").status.should eq(204)
    ApiSpec.store.paused?("mailers").should be_false
  end

  it "answers 404 for a queue that does not exist" do
    %w[pause resume clear].each do |action|
      reply = ApiSpec.post("/api/v1/queues/ghost/#{action}")
      reply.status.should eq(404)
      reply["error"]["code"].as_s.should eq("not_found")
    end
  end

  it "stores a desired concurrency that workers follow, and validates it" do
    ApiSpec.call("PUT", "/api/v1/queues/default/concurrency", %({"concurrency":12})).status.should eq(204)
    ApiSpec.store.desired_concurrency("default").try(&.[:count]).should eq(12)
    ApiSpec.get("/api/v1/queues")["items"][0]["concurrency"].as_i.should eq(12)

    [%({"concurrency":0}), %({"concurrency":100000}), %({"concurrency":3000000000}), %({"concurrency":"many"}), %({})].each do |body|
      ApiSpec.call("PUT", "/api/v1/queues/default/concurrency", body).status.should eq(422)
    end
  end

  it "clears the waiting jobs of one queue only" do
    ApiSpec.store.enqueue(ApiSpecJob.new("default"))
    ApiSpec.store.enqueue(ApiSpecJob.new("mailers"))

    ApiSpec.post("/api/v1/queues/default/clear").status.should eq(204)

    sizes = ApiSpec.get("/api/v1/queues")["items"].as_a.map { |q| {q["name"].as_s, q["size"].as_i} }
    sizes.should eq([{"default", 0}, {"mailers", 1}])
  end

  it "lists live workers with the fields the console shows" do
    JoobQ::WorkerRegistry.new(ApiSpec.store, "node-a:1").beat

    workers = ApiSpec.get("/api/v1/workers")["items"].as_a

    workers.size.should eq(1)
    workers.first["id"].as_s.should eq("node-a:1")
    %w[host pid version started_at status queues concurrency fibers_active rss_kb cpu_pct last_heartbeat].each do |key|
      workers.first[key]?.should_not be_nil
    end
  end
end

describe "queue discovery" do
  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    ApiSpec.reset
  end

  it "includes queues that only Redis knows about: processed counters and what workers serve" do
    ApiSpec.store.redis.hset("joobq:stats:processed", "reports", "10")
    JoobQ::WorkerRegistry.new(ApiSpec.store, "node-a:1").beat # advertises the queues of this process (none configured here)

    names = ApiSpec.get("/api/v1/queues")["items"].as_a.map { |q| q["name"].as_s }

    names.should eq(["default", "mailers", "reports"])
    ApiSpec.post("/api/v1/queues/reports/pause").status.should eq(204) # and they can be managed
  end
end
