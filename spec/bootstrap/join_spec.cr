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
    property retry_after : Int32? = nil
    getter asked = [] of String?

    def etag : String
      %("#{Digest::SHA256.hexdigest({values, licence, pro}.to_json)[0, 16]}")
    end

    def fetch : Join::Fetch
      ->(sent : String?) {
        @asked << sent
        @raise_error.try { |error| raise error }
        return Join::Answer.new(@status, nil, %({"error":{"code":"invalid_join_token"}}), @retry_after) unless @status == 200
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

  # A clock the specs move: it starts long after the process started, so a restart is not held by the settle time.
  class Clock
    property now : Time::Instant = Time.instant

    def proc : Proc(Time::Instant)
      -> { @now }
    end
  end

  def self.join(server : Server, operator = Set(String).new, clock : Clock? = nil) : Join
    clock ||= Clock.new
    join = Join.new("https://joobq.example", TOKEN, operator, server.fetch, clock.proc)
    clock.now += Join::RESTART_SETTLE + 1.second
    join
  end

  # Refreshes until the worker acts (the answer is confirmed), at most `CONFIRMATIONS` times.
  def self.confirm(join : Join, hooks) : Join::Change?
    on_pro, on_restart, on_revoked = hooks
    result = nil
    Join::CONFIRMATIONS.times { result = join.refresh(on_pro, on_restart, on_revoked) }
    result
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
    JW.confirm(join, {on_pro, on_restart, on_revoked}).should eq(JW::Join::Change::Pro)
    calls.pro.map(&.pro).should eq(["pro-2"])
    server.licence = "lic.v2.sig"
    JW.confirm(join, {on_pro, on_restart, on_revoked}).should eq(JW::Join::Change::Pro)
    calls.restarts[0].should eq(0)
    join.refresh(on_pro, on_restart, on_revoked).should eq(JW::Join::Change::None)

    server.values = server.values.merge({"REDIS_POOL_SIZE" => "40"})
    JW.confirm(join, {on_pro, on_restart, on_revoked}).should eq(JW::Join::Change::Restart)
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
    JW.confirm(join, {on_pro, on_restart, on_revoked}).should be_nil
    calls.revoked[0].should eq(1)
    calls.restarts[0].should eq(0)
  end

  it "acts on a change or a refusal only once three answers in a row agree: replicas in a rollout do not flap workers" do
    server = JW::Server.new
    join = JW.join(server)
    join.start({} of String => String, pause: JW.no_pause)
    calls = JW::Calls.new
    on_pro, on_restart, on_revoked = JW.hooks(calls)
    old_values, old_pro = server.values, server.pro
    new_values = old_values.merge({"REDIS_POOL_SIZE" => "40"})
    # Round robin over an old and a new replica: the old one answers 304, the new one the changed bundle.
    6.times do |i|
      server.values = i.even? ? new_values : old_values
      join.refresh(on_pro, on_restart, on_revoked).should eq(i.even? ? nil : JW::Join::Change::None)
    end
    # A proxy answering 401 now and then, between good answers.
    6.times do |i|
      server.status = i.even? ? 401 : 200
      join.refresh(on_pro, on_restart, on_revoked)
    end
    # Two replicas with two different new bundles.
    6.times do |i|
      server.values = old_values.merge({"REDIS_POOL_SIZE" => i.even? ? "40" : "41"})
      join.refresh(on_pro, on_restart, on_revoked).should be_nil
    end
    # A Pro key that comes and goes is not applied either.
    server.values = old_values
    4.times do |i|
      server.pro = i.even? ? "pro-2" : old_pro
      join.refresh(on_pro, on_restart, on_revoked)
    end
    {calls.restarts[0], calls.revoked[0], calls.pro.size}.should eq({0, 0, 0})
    # An unreachable server between two answers starts the count again.
    server.values = new_values
    2.times { join.refresh(on_pro, on_restart, on_revoked).should be_nil }
    server.raise_error = IO::Error.new("reset")
    join.refresh(on_pro, on_restart, on_revoked).should be_nil
    server.raise_error = nil
    2.times { join.refresh(on_pro, on_restart, on_revoked).should be_nil }
    calls.restarts[0].should eq(0)
    # Confirming answers are asked for sooner.
    join.next_wait(1.minute).should eq(JW::Join::CONFIRM_EVERY)
    # The third agreeing answer restarts.
    join.refresh(on_pro, on_restart, on_revoked).should eq(JW::Join::Change::Restart)
    calls.restarts[0].should eq(1)
  end

  it "waits out a 429 without starting the count again: workers behind one address keep confirming" do
    server = JW::Server.new
    join = JW.join(server)
    join.start({} of String => String, pause: JW.no_pause)
    calls = JW::Calls.new
    on_pro, on_restart, on_revoked = JW.hooks(calls)
    server.values = server.values.merge({"REDIS_POOL_SIZE" => "40"})
    join.refresh(on_pro, on_restart, on_revoked).should be_nil
    server.status, server.retry_after = 429, 30
    join.refresh(on_pro, on_restart, on_revoked).should be_nil
    join.next_wait(1.minute).should eq(30.seconds)
    join.next_wait(1.minute).should eq(JW::Join::CONFIRM_EVERY)
    server.status = 200
    join.refresh(on_pro, on_restart, on_revoked).should be_nil
    join.refresh(on_pro, on_restart, on_revoked).should eq(JW::Join::Change::Restart)
    # Refusals are counted across a 429 too.
    server = JW::Server.new
    stopping = JW.join(server)
    stopping.start({} of String => String, pause: JW.no_pause)
    {401, 429, 401, 401}.each do |status|
      server.status = status
      stopping.refresh(on_pro, on_restart, on_revoked)
    end
    calls.revoked[0].should eq(1)
  end

  it "waits at least the Retry-After of a 429 at the start" do
    server = JW::Server.new
    server.status, server.retry_after = 429, 20
    waited = [] of Time::Span
    join = JW.join(server)
    pause = ->(span : Time::Span) { waited << span; server.status = 200; nil }
    join.start({} of String => String, wait: 1.minute, pause: pause)
    waited.should eq([20.seconds])
  end

  it "stops after three refusals in a row, not before" do
    server = JW::Server.new
    join = JW.join(server)
    join.start({} of String => String, pause: JW.no_pause)
    calls = JW::Calls.new
    on_pro, on_restart, on_revoked = JW.hooks(calls)
    server.status = 401
    2.times { join.refresh(on_pro, on_restart, on_revoked) }
    calls.revoked[0].should eq(0)
    join.refresh(on_pro, on_restart, on_revoked)
    calls.revoked[0].should eq(1)
  end

  it "does not restart within five minutes of its start, then does once the change still stands; Pro waits for no one" do
    server = JW::Server.new
    clock = JW::Clock.new
    join = JW::Join.new("https://joobq.example", JW::TOKEN, Set(String).new, server.fetch, clock.proc)
    join.start({} of String => String, pause: JW.no_pause)
    calls = JW::Calls.new
    on_pro, on_restart, on_revoked = JW.hooks(calls)
    server.pro = "pro-2"
    JW.confirm(join, {on_pro, on_restart, on_revoked}).should eq(JW::Join::Change::Pro)
    server.values = server.values.merge({"REDIS_POOL_SIZE" => "40"})
    5.times { join.refresh(on_pro, on_restart, on_revoked).should be_nil }
    clock.now += JW::Join::RESTART_SETTLE - 1.second
    join.refresh(on_pro, on_restart, on_revoked).should be_nil
    calls.restarts[0].should eq(0)
    clock.now += 2.seconds
    join.refresh(on_pro, on_restart, on_revoked).should eq(JW::Join::Change::Restart)
    calls.restarts[0].should eq(1)
  end

  it "skips a value with a control character instead of crashing" do
    server = JW::Server.new
    server.values = {"REDIS_HOST" => "redis\0.internal", "REDIS_PASS" => "pw\nX-Injected: 1", "REDIS_PORT" => "6380"}
    env = {} of String => String
    JW.join(server).start(env, pause: JW.no_pause).should eq(["REDIS_PORT"])
    env.should eq({"REDIS_PORT" => "6380"})
  end
end
