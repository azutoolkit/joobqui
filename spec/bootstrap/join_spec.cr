require "spec"
require "digest/sha256"
require "../../src/services/bootstrap/join"

# A `--worker` that joins by token (`Bootstrap::Join`), against a fake server.
module JoinWorkerSpec
  alias Join = JoobQUI::Bootstrap::Join

  TOKEN = "jq_join_#{"ab" * 32}"

  class Server
    property status = 200
    property values = {"REDIS_HOST" => "redis.internal", "REDIS_PASS" => "pw", "JOOBQUI_PAYLOAD_KEYS" => "k1:abc"}
    property licence : String? = "lic.v1.sig"
    property pro : String? = "pro-1"
    property raise_error : Exception? = nil
    getter asked = [] of String?

    def etag : String
      %("#{Digest::SHA256.hexdigest({values, licence, pro}.to_json)[0, 16]}")
    end

    def fetch : Join::Fetch
      ->(sent : String?) {
        @asked << sent
        @raise_error.try { |error| raise error }
        return Join::Answer.new(@status, nil, %({"error":{"code":"invalid_join_token"}})) unless @status == 200
        return Join::Answer.new(304, etag, "") if sent == etag
        Join::Answer.new(200, etag, {v: 1, values: @values, licence: @licence, pro: @pro}.to_json)
      }
    end
  end

  record Calls, pro = [] of Join::Bundle, restarts = [0], revoked = [0]

  def self.hooks(calls : Calls)
    {
      ->(bundle : Join::Bundle) { calls.pro << bundle; nil },
      -> { calls.restarts[0] += 1; nil },
      -> { calls.revoked[0] += 1; nil },
    }
  end

  def self.join(server : Server, operator = Set(String).new) : Join
    Join.new("https://joobq.example", TOKEN, operator, server.fetch)
  end

  def self.no_pause : Proc(Time::Span, Nil)
    ->(_span : Time::Span) { nil }
  end
end

private alias JW = JoinWorkerSpec

describe JoobQUI::Bootstrap::Join do
  it "is asked for by a --worker with either variable, and needs both, an https address and a join token" do
    JW::Join.requested?(["--worker"], {"JOOBQUI_URL" => "https://q.example"}).should be_true
    JW::Join.requested?(["--worker"], {} of String => String).should be_false
    JW::Join.requested?([] of String, {"JOOBQUI_URL" => "https://q.example", "JOOBQUI_JOIN_TOKEN" => JW::TOKEN}).should be_false
    expect_raises(JW::Join::Invalid, /both needed/) { JW::Join.from_env({"JOOBQUI_JOIN_TOKEN" => JW::TOKEN}) }
    expect_raises(JW::Join::Invalid, /not a join token/) { JW::Join.from_env({"JOOBQUI_URL" => "https://q.example", "JOOBQUI_JOIN_TOKEN" => "jq_abc"}) }
    expect_raises(JW::Join::Invalid, /https/) { JW::Join.origin("http://q.example") }
    expect_raises(JW::Join::Invalid, /without a path/) { JW::Join.origin("https://q.example/console") }
    JW::Join.origin("http://localhost:4000").should eq("http://localhost:4000")
    JW::Join.origin("http://127.0.0.1:4000/").should eq("http://127.0.0.1:4000")
    JW::Join.origin("https://Q.example:4444").should eq("https://Q.example:4444")
  end

  it "takes the token out of the environment and never shows it" do
    env = {"JOOBQUI_URL" => "https://q.example", "JOOBQUI_JOIN_TOKEN" => JW::TOKEN}
    join = JW::Join.from_env(env)
    env.has_key?("JOOBQUI_JOIN_TOKEN").should be_false
    join.inspect.should_not contain(JW::TOKEN)
    join.origin.should eq("https://q.example")
  end

  it "fills only what the environment leaves unset: the operator's environment wins" do
    server = JW::Server.new
    env = {"REDIS_HOST" => "redis.local"}
    join = JW.join(server, Set{"REDIS_HOST"})
    filled = join.start(env, pause: JW.no_pause)
    filled.sort.should eq(%w[JOOBQUI_PAYLOAD_KEYS REDIS_PASS])
    env["REDIS_HOST"].should eq("redis.local")
    env["REDIS_PASS"].should eq("pw")
    join.bundle.not_nil!.pro.should eq("pro-1")
    join.bundle.inspect.should_not contain("pw")
    JW::Join.current.should eq(join)
  end

  it "ignores names a bundle may not carry" do
    server = JW::Server.new
    server.values = {"REDIS_HOST" => "r", "LD_PRELOAD" => "/tmp/x.so", "DATABASE_URL" => "postgres://x", "SESSION_SECRET" => "s"}
    env = {} of String => String
    JW.join(server).start(env, pause: JW.no_pause)
    env.should eq({"REDIS_HOST" => "r"})
  end

  it "waits for the server at the start, and stops at once on a refused token" do
    server = JW::Server.new
    server.raise_error = IO::Error.new("connection refused")
    expect_raises(JW::Join::Unavailable, /could not be reached/) { JW.join(server).start({} of String => String, wait: 3.seconds, pause: ->(_s : Time::Span) { sleep 1.millisecond; nil }) }
    server.asked.size.should be > 1
    server.raise_error = nil
    server.status = 401
    asked = server.asked.size
    expect_raises(JW::Join::Revoked) { JW.join(server).start({} of String => String, pause: JW.no_pause) }
    (server.asked.size - asked).should eq(1)
    server.status = 403
    expect_raises(JW::Join::Invalid, /HTTPS/) { JW.join(server).start({} of String => String, pause: JW.no_pause) }
  end

  it "does nothing on 304, applies a new Pro key or licence in place, restarts on any other change" do
    server = JW::Server.new
    join = JW.join(server)
    join.start({} of String => String, pause: JW.no_pause)
    calls = JW::Calls.new
    on_pro, on_restart, on_revoked = JW.hooks(calls)

    join.refresh(on_pro, on_restart, on_revoked).should eq(JW::Join::Change::None)
    server.asked.last.should eq(server.etag)

    server.pro = "pro-2"
    join.refresh(on_pro, on_restart, on_revoked).should eq(JW::Join::Change::Pro)
    calls.pro.map(&.pro).should eq(["pro-2"])
    server.licence = "lic.v2.sig"
    join.refresh(on_pro, on_restart, on_revoked).should eq(JW::Join::Change::Pro)
    calls.restarts[0].should eq(0)

    server.values = server.values.merge({"REDIS_POOL_SIZE" => "40"})
    join.refresh(on_pro, on_restart, on_revoked).should eq(JW::Join::Change::Restart)
    calls.restarts[0].should eq(1)
    calls.revoked[0].should eq(0)
  end

  it "does not restart for a value the operator's environment sets" do
    server = JW::Server.new
    join = JW.join(server, Set{"REDIS_HOST"})
    join.start({"REDIS_HOST" => "mine"}, pause: JW.no_pause)
    calls = JW::Calls.new
    on_pro, on_restart, on_revoked = JW.hooks(calls)
    server.values = server.values.merge({"REDIS_HOST" => "elsewhere"})
    join.refresh(on_pro, on_restart, on_revoked).should eq(JW::Join::Change::None)
    calls.restarts[0].should eq(0)
  end

  it "stops on a revoked token, and keeps running while the server cannot be reached" do
    server = JW::Server.new
    join = JW.join(server)
    join.start({} of String => String, pause: JW.no_pause)
    calls = JW::Calls.new
    on_pro, on_restart, on_revoked = JW.hooks(calls)
    server.raise_error = Socket::ConnectError.new("refused")
    join.refresh(on_pro, on_restart, on_revoked).should be_nil
    server.raise_error = nil
    server.status = 503
    join.refresh(on_pro, on_restart, on_revoked).should be_nil
    calls.revoked[0].should eq(0)
    server.status = 401
    join.refresh(on_pro, on_restart, on_revoked).should be_nil
    calls.revoked[0].should eq(1)
    calls.restarts[0].should eq(0)
  end
end
