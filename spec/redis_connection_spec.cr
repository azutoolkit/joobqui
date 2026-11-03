require "spec"
require "../src/services/api"

# The connection code against a throwaway Redis (`JOOBQ_ENV=test`, see the spec script). TLS is not exercised here:
# it is covered by the parsing specs only, because a TLS Redis is not part of this setup.
private def test_redis : JoobQUI::RedisConfig?
  return unless ENV["JOOBQ_ENV"]? == "test"

  config = JoobQUI::RedisConfig.from_env
  config.pool(1, 1.0).ping == "PONG" ? config : nil
rescue
  nil
end

private class StoreProbeJob
  include JoobQ::Job

  def initialize
    @queue = "store_probe"
    @retries = 0
    @max_retries = 0
  end

  def perform
  end
end

private ACL_USER = "joobqui_spec_user"
private ACL_PASS = "p@ss/w:rd#1"

describe JoobQUI::RedisConfig do
  it "connects with the plain settings" do
    config = test_redis || pending!("Redis not reachable")
    config.client.ping.should eq("PONG")
    config.pool(2, 1.0).ping.should eq("PONG")
  end

  it "selects the database it is given, on every pooled connection" do
    base = test_redis || pending!("Redis not reachable")
    config = JoobQUI::RedisConfig.new(base.host, base.port, database: 7)
    key = "joobqui:spec:db-#{Random::Secure.hex(4)}"
    pool = config.pool(2, 1.0)
    begin
      pool.set(key, "in seven")
      config.client.get(key).should eq("in seven")
      base.client.get(key).should be_nil # database 0 does not have it
    ensure
      pool.del(key)
    end
  end

  describe "with an ACL user" do
    it "authenticates as that user, again after a reconnect, and refuses a wrong password" do
      base = test_redis || pending!("Redis not reachable")
      admin = base.client
      admin.command(["ACL", "SETUSER", ACL_USER, "on", ">#{ACL_PASS}", "~joobqui:spec:acl:*", "+@all"])
      begin
        config = JoobQUI::RedisConfig.new(base.host, base.port, ACL_USER, ACL_PASS)
        client = config.client
        client.command(["ACL", "WHOAMI"]).should eq(ACL_USER)
        client.set("joobqui:spec:acl:ok", "1").should eq("OK")
        expect_raises(::Redis::Error, /NOPERM/) { client.set("joobqui:spec:acl-outside", "1") } # the user's key pattern is enforced

        pooled = config.pool(1, 1.0)
        pooled.command(["ACL", "WHOAMI"]).should eq(ACL_USER)
        admin.command(["CLIENT", "KILL", "USER", ACL_USER]) # drops the connection: the shard reconnects, and must authenticate again
        pooled.command(["ACL", "WHOAMI"]).should eq(ACL_USER)

        wrong = JoobQUI::RedisConfig.new(base.host, base.port, ACL_USER, "not the password")
        error = expect_raises(::Redis::Error) { wrong.client }
        error.message.to_s.should_not contain(ACL_PASS)
        error.message.to_s.should_not contain("not the password")
      ensure
        admin.del("joobqui:spec:acl:ok")
        admin.command(["ACL", "DELUSER", ACL_USER])
      end
    end
  end
end

describe JoobQUI::ConfiguredRedisStore do
  it "is a JoobQ store over the configured pool, and can be installed as the process's store" do
    base = test_redis || pending!("Redis not reachable")
    original = JoobQ::RedisStore.instance
    joobq = JoobQ::Configure.new
    store = JoobQUI::ConfiguredRedisStore.new(JoobQUI::RedisConfig.new(base.host, base.port, database: 6), 3, 1.0)
    begin
      store.install(joobq)
      JoobQ::RedisStore.instance.should be(store)
      joobq.store.should be(store)

      store.redis.set("joobqui:spec:store", "yes")
      store.redis.get("joobqui:spec:store").should eq("yes")
      base.client.get("joobqui:spec:store").should be_nil # it is in database 6
      store.health_check["status"].should eq("healthy")
      store.health_check["pool_size"].should eq(3)
    ensure
      store.redis.del("joobqui:spec:store")
      JoobQ::RedisStore.install(original)
    end
  end

  it "is the store of queues built after it is installed (as the YAML load builds them, lazily)" do
    base = test_redis || pending!("Redis not reachable")
    original = JoobQ::RedisStore.instance
    original_config = JoobQ.config
    joobq = JoobQ::Configure.new
    store = JoobQUI::ConfiguredRedisStore.new(JoobQUI::RedisConfig.new(base.host, base.port, database: 6), 3, 1.0)
    begin
      store.install(joobq)
      JoobQ.set_config(joobq)
      JoobQ::Queue(StoreProbeJob).new("store_probe", 1).store.should be(store)
    ensure
      JoobQ.set_config(original_config)
      JoobQ::RedisStore.install(original)
    end
  end

  it "leaves JoobQ's own store alone when the settings ask for nothing it lacks" do
    original = JoobQ::RedisStore.instance
    JoobQUI::ConfiguredRedisStore.install_from_env(JoobQUI::RedisConfig.new("localhost", 6379, password: "x"))
    JoobQ::RedisStore.instance.should be(original)
  end
end
