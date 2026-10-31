require "./support"

describe "JoobQUI::Api::LoginThrottle backed by Redis" do
  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    ApiSpec.reset
  end

  shared = ->(name : String, limit : Int32, window : Time::Span) do
    JoobQUI::Api::LoginThrottle.new(limit, window, redis: -> { ApiSpec.store.redis }, name: name)
  end

  it "is one count for every instance that shares the Redis" do
    one, two = shared.call("t", 3, 1.minute), shared.call("t", 3, 1.minute)

    2.times { one.failed("ada") }
    two.failed("ada")

    one.retry_after("ada").should_not be_nil
    two.retry_after("ada").should_not be_nil
    two.retry_after("grace").should be_nil
    shared.call("other", 3, 1.minute).retry_after("ada").should be_nil # a different throttle, a different count
  end

  it "lets only `limit` of a parallel burst through, even across instances" do
    throttles = Array.new(4) { shared.call("burst", 3, 1.minute) }
    answers = Channel(Int32?).new

    40.times { |i| spawn { answers.send(throttles[i % 4].attempt("busy")) } }
    allowed = 0
    40.times { allowed += 1 if answers.receive.nil? }

    allowed.should eq(3)
  end

  it "says how long to wait, and lets the oldest failure age out" do
    throttle = shared.call("age", 2, 1.second)
    throttle.failed("a")
    throttle.failed("a")
    throttle.retry_after("a").should eq(1)

    sleep 1.1.seconds

    throttle.retry_after("a").should be_nil
    throttle.attempt("a").should be_nil
  end

  it "does not record the attempt it refuses, and forgets everything on success" do
    throttle = shared.call("ok", 1, 1.minute)
    throttle.attempt("a").should be_nil
    throttle.attempt("a").should_not be_nil

    ApiSpec.store.redis.zcard("#{JoobQUI::Api::LoginThrottle::PREFIX}ok:#{Digest::SHA256.hexdigest("a")}").should eq(1)

    throttle.succeeded("a")
    throttle.retry_after("a").should be_nil
    ApiSpec.store.redis.keys("#{JoobQUI::Api::LoginThrottle::PREFIX}*").should be_empty
  end

  it "keeps no client address or user name in Redis, and lets its keys expire" do
    throttle = shared.call("pii", 2, 30.seconds)
    throttle.failed("203.0.113.9|ada@example.com")

    keys = ApiSpec.store.redis.keys("#{JoobQUI::Api::LoginThrottle::PREFIX}*").map(&.as(String))
    keys.size.should eq(1)
    keys.first.should_not contain("203.0.113.9")
    keys.first.should_not contain("ada")
    ApiSpec.store.redis.pttl(keys.first).as(Int64).should be_close(30_000, 2_000)
  end

  it "does not let a flood of failures grow without bound" do
    throttle = shared.call("flood", 2, 1.minute)

    50.times { throttle.failed("x") }

    ApiSpec.store.redis.zcard("#{JoobQUI::Api::LoginThrottle::PREFIX}flood:#{Digest::SHA256.hexdigest("x")}").should eq(4)
  end

  it "counts in memory, and does not fail, when Redis cannot answer" do
    dead = -> { ::Redis::PooledClient.new(host: "127.0.0.1", port: 1, connect_timeout: 0.2.seconds, command_timeout: 0.2.seconds) }
    throttle = JoobQUI::Api::LoginThrottle.new(2, 1.minute, redis: dead, name: "dead")

    throttle.attempt("a").should be_nil
    throttle.attempt("a").should be_nil
    throttle.attempt("a").should_not be_nil # still limited, by this instance's own count
    throttle.retry_after("a").should_not be_nil
    throttle.retry_after("b").should be_nil
    throttle.succeeded("a")
    throttle.retry_after("a").should be_nil
  end
end
