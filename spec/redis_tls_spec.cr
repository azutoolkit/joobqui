require "spec"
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
