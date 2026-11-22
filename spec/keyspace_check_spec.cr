require "log/spec"
require "../src/joobqui"
require "./api/support"

# A 0.8 process on a Redis that still holds the 0.7 keys reads it as empty; at boot it says so, in the log, naming the task.
describe JoobQUI::KeyspaceCheck do
  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    ApiSpec.reset
  end

  it "logs an error naming keyspace:migrate when 0.7 keys are still in Redis, and says it did" do
    ApiSpec.store.redis.hset("joobq:stats:processed", "default", "3")

    found = false
    Log.capture("joobqui.keyspace") do |logs|
      found = JoobQUI::KeyspaceCheck.run(ApiSpec.store, ["default"])
      logs.check(:error, /keyspace:migrate/)
    end

    found.should be_true
  end

  it "notices the bare list of a queue it knows" do
    ApiSpec.store.redis.rpush("ks-known", %({"jid":"x"}))

    JoobQUI::KeyspaceCheck.run(ApiSpec.store, ["ks-known"]).should be_true
  end

  it "says nothing on a Redis that is empty or already in the v1 keyspace" do
    ApiSpec.store.redis.rpush(JoobQ::Keys.queue("default"), %({"jid":"x"}))
    ApiSpec.store.redis.hset(JoobQ::Keys.stat("processed"), "default", "3")

    Log.capture("joobqui.keyspace") do |logs|
      JoobQUI::KeyspaceCheck.run(ApiSpec.store, ["default"]).should be_false
      logs.empty
    end
  end

  it "does not stop the start when Redis cannot be asked" do
    broken = JoobQ::RedisStore.new(host: "127.0.0.1", port: 1, password: nil, pool_size: 1, pool_timeout: 0.2)

    JoobQUI::KeyspaceCheck.run(broken, ["default"]).should be_false
  end
end
