require "./support"

# The specs flush their Redis, so a second run on the same Redis must stop instead of flushing under the first.
describe "ApiSpec.flush_under_lock" do
  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    ApiSpec.reset
  end

  after_each { ApiSpec.reset if ApiSpec.redis_up? }

  it "flushes and holds the lock for this run" do
    redis = ApiSpec.store.redis
    redis.set("isolation:left-over", "1")

    ApiSpec.flush_under_lock.should be_nil

    redis.exists("isolation:left-over").should eq(0)
    redis.get(ApiSpec::RUN_LOCK).should eq(ApiSpec.run_id)
    redis.ttl(ApiSpec::RUN_LOCK).should be > 0
  end

  it "flushes nothing and names the holder while another run holds the lock" do
    redis = ApiSpec.store.redis
    redis.set(ApiSpec::RUN_LOCK, "other-host:4242:abc")
    redis.set("isolation:theirs", "1")

    ApiSpec.flush_under_lock.should eq("other-host:4242:abc")

    redis.exists("isolation:theirs").should eq(1)
    redis.get(ApiSpec::RUN_LOCK).should eq("other-host:4242:abc")
  ensure
    ApiSpec.store.redis.set(ApiSpec::RUN_LOCK, ApiSpec.run_id)
  end
end
