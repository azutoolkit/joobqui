require "spec"
require "log/spec"
require "./support/tls_redis"
require "../src/services/api"

# TLS connections against the disposable servers of `TlsRedis` (never the shared spec Redis).
private def tls_config(port : Int32, ca : String? = nil) : JoobQUI::RedisConfig
  env = {"REDIS_URL" => "rediss://localhost:#{port}"}
  ca.try { |path| env["REDIS_CA_FILE"] = path }
  JoobQUI::RedisConfig.from_env(env)
end

describe "Redis over TLS" do
  before_all { TlsRedis.start }
  after_all { TlsRedis.stop }

  it "connects to a server whose certificate the CA file signed, for its name" do
    tls = TlsRedis.fixture
    tls_config(tls.right.port, tls.ca).client.ping.should eq("PONG")
  end

  it "connects through the pool too" do
    tls = TlsRedis.fixture
    tls_config(tls.right.port, tls.ca).pool(1, 1.0).ping.should eq("PONG")
  end

  it "refuses the server without the CA file: the chain is checked against the system's authorities" do
    tls = TlsRedis.fixture
    # The shard wraps the handshake's OpenSSL::SSL::Error in its own connection error.
    expect_raises(Redis::CannotConnectError, /certificate verify failed/) { tls_config(tls.right.port).client.ping }
    expect_raises(Redis::CannotConnectError, /certificate verify failed/) { tls_config(tls.right.port).pool(1, 1.0).ping }
  end

  it "refuses a chain-valid certificate issued for another name, on a single connection" do
    tls = TlsRedis.fixture
    expect_raises(Redis::CannotConnectError, /certificate verify failed/) { tls_config(tls.wrong.port, tls.ca).client.ping }
  end

  it "refuses a chain-valid certificate issued for another name, through the pool" do
    tls = TlsRedis.fixture
    expect_raises(Redis::CannotConnectError, /certificate verify failed/) { tls_config(tls.wrong.port, tls.ca).pool(1, 1.0).ping }
  end

  it "refuses a chain-valid certificate issued for another name, through the store" do
    tls = TlsRedis.fixture
    config = tls_config(tls.wrong.port, tls.ca)
    expect_raises(Redis::CannotConnectError, /certificate verify failed/) { JoobQUI::ConfiguredRedisStore.new(config, 1, 1.0).redis.ping }
  end

  it "still connects to the right certificate through the store" do
    tls = TlsRedis.fixture
    JoobQUI::ConfiguredRedisStore.new(tls_config(tls.right.port, tls.ca), 1, 1.0).redis.ping.should eq("PONG")
  end

  it "checks an IP address against the certificate's IP entries, from a URL or from REDIS_HOST" do
    tls = TlsRedis.fixture
    by_url = ->(port : Int32) { JoobQUI::RedisConfig.from_env({"REDIS_URL" => "rediss://127.0.0.1:#{port}", "REDIS_CA_FILE" => tls.ca}) }
    by_host = ->(port : Int32) do
      JoobQUI::RedisConfig.from_env({"REDIS_HOST" => "127.0.0.1", "REDIS_PORT" => port.to_s, "REDIS_TLS" => "true", "REDIS_CA_FILE" => tls.ca})
    end
    [by_url, by_host].each do |config|
      config.call(tls.right.port).client.ping.should eq("PONG") # IP:127.0.0.1 is in the SAN
      # `wrong` names redis.invalid only: no IP entry matches.
      expect_raises(Redis::CannotConnectError, /certificate verify failed/) { config.call(tls.wrong.port).client.ping }
    end
  end

  it "has no host to check on a unix socket: the parser refuses TLS there" do
    [{"REDIS_URL" => "unix:///x.sock", "REDIS_TLS" => "true"}].each do |env|
      expect_raises(JoobQUI::RedisConfig::Invalid, "A Redis unix socket cannot use TLS") { JoobQUI::RedisConfig.from_env(env) }
    end
  end

  it "connects to any name with REDIS_TLS_VERIFY=false and no CA file, and says it is NOT verified" do
    tls = TlsRedis.fixture
    config = JoobQUI::RedisConfig.from_env({"REDIS_URL" => "rediss://localhost:#{tls.wrong.port}", "REDIS_TLS_VERIFY" => "false"})
    config.client.ping.should eq("PONG")
    config.describe.should contain("tls, NOT verified")
    Log.capture("joobqui.redis") do |logs|
      JoobQUI::ConfiguredRedisStore.new(config, 1, 1.0).redis.ping.should eq("PONG")
      logs.check(:info, /Redis store uses localhost:#{tls.wrong.port}, tls, NOT verified/)
    end
  end
end

describe TlsRedis do
  it "marks an example pending when the servers are missing, and fails it when the environment requires them" do
    expect_raises(Spec::ExamplePending, "TLS redis-server not available: gone") do
      TlsRedis.unavailable!("gone", {} of String => String)
    end
    expect_raises(Spec::AssertionFailed, "TLS redis-server not available: gone") do
      TlsRedis.unavailable!("gone", {"JOOBQUI_REQUIRE_TLS_REDIS" => "1"})
    end
  end
end
