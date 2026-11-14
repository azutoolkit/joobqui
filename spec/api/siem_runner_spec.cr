require "./support"

# Slice 6 of #93 (RED): only the leader streams, and only on Enterprise. Interface assumed (the Implementer follows it):
#   Siem::Runner.new(streamer, backoff, leader : -> Bool, enterprise : -> Bool, configured : -> Bool, sleeper : Time::Span -> Nil,
#     idle : Time::Span = 5.seconds, stop_wait : Time::Span = 20.seconds); #tick : Time::Span is one iteration: unless leader AND
#     enterprise AND configured (read on every tick) it runs no pass and returns `idle`; else ONE `streamer.pass`, and returns
#     :failed -> backoff.failure(retry: last_failure == :retryable), :sent -> backoff.success + 0 s, else backoff.success + `idle`.
#     #start : self loops `sleeper.call(tick)` in a fiber; #stop : Nil ends it after the pass in progress, waiting at most `stop_wait`.
#   Server.new(..., siem_egress : Notifications::Egress? = nil); `#start` runs the runner (leader `Leaders.start("siem", redis)`, the
#     `enterprise` proc, `Settings::Live.value("JOOBQUI_SIEM_URL" / "_TOKEN")`, the Server's audit log), `#stop` stops it.
# Two real Servers share one Leaders registry per process, so two Runners on two Leaders stand in for them.
private alias Api = JoobQUI::Api

private URL    = "https://siem.example.com/ingest/path-9f3"
private TOKEN  = "tok-s3cr3t-value"
private CURSOR = "joobqui:siem:cursor"
private FP     = Digest::SHA256.hexdigest(URL)[0, 16]
private IDLE   = 5.seconds

{% if JoobQUI::Api::Siem.has_constant?(:Runner) %}
  private alias Runner = Api::Siem::Runner
{% else %}
  private class Runner # compiles the file before slice 6 exists: every call fails at run time
    def initialize(*args, **opts); end

    {% for name, type in {tick: "Time::Span", start: "self", stop: "Nil"} %}
      def {{name.id}} : {{type.id}}
        raise "JoobQUI::Api::Siem::Runner does not exist yet (slice 6)"
      end
    {% end %}
  end
{% end %}

# Records the posts (blocking on `gate` when set); with `checked` it runs the real address check first.
private class Destination < Api::Notifications::Egress
  getter posts = [] of String
  getter entered = ::Channel(String).new(1)
  property failure : Exception?
  property gate : ::Channel(Nil)?
  property? checked = false

  def post(url : String, body : String, headers : HTTP::Headers) : Int32
    check(url) if checked?
    @posts << body
    @gate.try { |gate| @entered.send(body); gate.receive? }
    raise @failure.not_nil! if @failure
    200
  end
end

private def ids(posts : Array(String)) : Array(Int64)
  posts.flat_map { |body| body.lines.map { |line| JSON.parse(line)["id"].as_i64 } }
end

private def logged(&) : Array(Log::Entry)
  logs = Log::MemoryBackend.new
  Log.setup("*", :debug, logs)
  yield
  logs.entries.dup
ensure
  Log.setup("*", :info, Log::IOBackend.new)
end

# Closures over locals of an `it` block make the compiler crawl: the background work is in plain methods.
private def stop_timed(runner : Runner)
  Channel(Time::Span).new(1).tap { |done| spawn { done.send(Time.measure { runner.stop }) } }
end

private def post_pause(server : Api::Server)
  Channel(Int32).new(1).tap { |done| spawn { done.send(ApiSpec.post("/api/v1/queues/default/pause", on: server).status) } }
end

private def within(seconds : Int32, what : String, channel : ::Channel(T)) : T forall T
  select
  when value = channel.receive then value
  when timeout(seconds.seconds) then fail what
  end
end

private def wait_for(&) : Bool
  100.times { return true if yield; sleep 50.milliseconds }
  false
end

private class Rig
  getter audit = Api::MemoryAuditLog.new
  getter dest = Destination.new
  getter redis : ::Redis::PooledClient = ApiSpec.store.redis
  property url : String? = URL
  property token : String? = TOKEN
  property enterprise = true
  @leaders = {} of String => JoobQUI::Leader

  def leader(owner : String) : JoobQUI::Leader # claims the `siem` lease when it is free
    @leaders[owner] ||= JoobQUI::Leader.new(JoobQUI::Lease.new(@redis, "siem", 30.seconds, owner)).tap(&.tick)
  end

  def runner(owner : String = "a", egress : Api::Notifications::Egress = @dest) : Runner
    lead = leader(owner)
    streamer = Api::Siem::Streamer.new(@audit, @redis, egress, -> { {url: @url, token: @token} }, -> { Time.utc }, owner)
    Runner.new(streamer, Api::Siem::Backoff.new, -> { lead.leader? }, -> { @enterprise }, -> { !@url.nil? && !@token.nil? },
      ->(_span : Time::Span) { sleep 5.milliseconds }, stop_wait: 300.milliseconds)
  end

  def rows(count : Int32, target : String = "t") : Nil
    count.times { @audit.write(Api::AuditEvent.new(0_i64, (Time.utc - 1.hour).to_unix_ms, "ada", "admin", "::1", "token.create", target, nil, "success", "r")) }
  end
end

describe "the SIEM runner" do
  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    ApiSpec.reset
  end
  after_each do
    JoobQUI::Leaders.stop_all
    JoobQUI::Settings::Live.reset
  end

  it "sends each row once and in id order from the one leader, and the other takes over when the lease is released" do
    rig = Rig.new
    a, b = rig.runner("a"), rig.runner("b")  # a leads
    {a.tick, b.tick}.should eq({IDLE, IDLE}) # a primes the empty log; b is not the leader
    rig.rows(3)
    {b.tick, rig.dest.posts.size, a.tick}.should eq({IDLE, 0, 0.seconds})
    rig.rows(2)
    rig.leader("a").stop # releases the lease
    rig.leader("b").tick.should be_true
    {a.tick, rig.dest.posts.size, b.tick}.should eq({IDLE, 1, 0.seconds})
    {ids(rig.dest.posts), rig.redis.get(CURSOR), b.tick, a.tick, rig.dest.posts.size}.should eq({(1_i64..5_i64).to_a, "#{FP}:5", IDLE, IDLE, 2})
  end

  {"is not the leader" => ->(rig : Rig) { rig.leader("a").stop }, "is not on Enterprise" => ->(rig : Rig) { rig.enterprise = false },
   "has no URL" => ->(rig : Rig) { rig.url = nil }, "has no token" => ->(rig : Rig) { rig.token = nil }}.each do |why, undo|
    it "makes no call and moves no cursor while this instance #{why}, and waits the idle time" do
      rig = Rig.new
      runner = rig.runner
      runner.tick.should eq(IDLE) # primed
      rig.rows(2)
      undo.call(rig)
      {runner.tick, rig.dest.posts.size, rig.redis.get(CURSOR)}.should eq({IDLE, 0, "#{FP}:0"})
    end
  end

  it "reads the Enterprise flag before every batch: turning it off between two batches stops the stream at once" do
    rig = Rig.new
    runner = rig.runner
    runner.tick
    rig.rows(600)
    runner.tick.should eq(0.seconds)
    rig.enterprise = false
    {runner.tick, ids(rig.dest.posts).size, rig.redis.get(CURSOR)}.should eq({IDLE, 500, "#{FP}:500"})
    rig.enterprise = true
    runner.tick.should eq(0.seconds)
    ids(rig.dest.posts).should eq((1_i64..600_i64).to_a)
  end

  it "waits 1, 2, 4 ... 300 s through the runner while the destination fails, 300 s when it cannot be fixed, and starts over after a success" do
    rig = Rig.new
    runner = rig.runner
    runner.tick
    rig.rows(1)
    rig.dest.failure = Api::Notifications::DeliveryFailed.new("answered 503", retry: true, http_status: 503)
    Array(Float64).new(11) { runner.tick.total_seconds }.should eq([1.0, 2.0, 4.0, 8.0, 16.0, 32.0, 64.0, 128.0, 256.0, 300.0, 300.0])
    rig.dest.failure = Api::Notifications::DeliveryFailed.new("answered 404", retry: false, http_status: 404)
    runner.tick.should eq(300.seconds)
    rig.dest.failure = nil
    {runner.tick, runner.tick}.should eq({0.seconds, IDLE}) # sent, then nothing left
    rig.rows(1)
    rig.dest.failure = Api::Notifications::DeliveryFailed.new("answered 500", retry: true, http_status: 500)
    runner.tick.should eq(1.second)
  end

  it "stops its fiber after the pass in progress, and a destination that never answers delays the stop by at most stop_wait" do
    rig = Rig.new
    rig.dest.gate = gate = ::Channel(Nil).new
    runner = rig.runner.start
    wait_for { rig.redis.get(CURSOR) }.should be_true # primed
    rig.rows(1)
    within(3, "the runner never sent the row", rig.dest.entered)
    within(3, "stop hung on a blocked destination", stop_timed(runner)).should be < 2.seconds
    gate.close # the pass in progress finishes: the row is delivered, and nothing runs after it
    wait_for { rig.redis.get(CURSOR) == "#{FP}:1" }.should be_true
    rig.rows(1) # the stopped runner leaves it alone
    sleep 100.milliseconds
    {rig.dest.posts.size, rig.redis.get(CURSOR)}.should eq({1, "#{FP}:1"})
  end

  it "has Leaders.stop_all release the siem lease" do
    leader = JoobQUI::Leaders.start("siem", ApiSpec.store.redis)
    {leader.leader?, ApiSpec.store.redis.get("joobqui:lease:siem").nil?}.should eq({true, false})
    JoobQUI::Leaders.stop_all
    ApiSpec.store.redis.get("joobqui:lease:siem").should be_nil
  end

  it "answers a request that writes an audit row without waiting for the destination, which then receives the row" do
    JoobQUI::Settings::Live.replace({"JOOBQUI_SIEM_URL" => URL, "JOOBQUI_SIEM_TOKEN" => TOKEN} of String => String?)
    dest = Destination.new
    dest.gate = gate = ::Channel(Nil).new
    server = built(dest)
    begin
      server.start
      wait_for { ApiSpec.store.redis.get(CURSOR) }.should be_true # primed
      within(3, "the request waited for the destination", post_pause(server)).should eq(204)
      within(8, "the audit row never reached the destination", dest.entered).should contain("/queues/default/pause")
    ensure
      gate.close
      server.stop
    end
  end

  {"an http:// address" => "http://siem.example.com/in", "an address inside the network" => "https://internal.example.com/in"}.each do |why, url|
    it "refuses #{why} set by the environment at send time: no call, a permanent wait, one warning without the URL" do
      resolver = ->(host : String) { [Socket::IPAddress.new(host.starts_with?("internal") ? "10.0.0.1" : "93.184.216.34", 0)] }
      checked = Destination.new(allow_private: false, resolver: resolver)
      checked.checked = true
      rig = Rig.new
      rig.url = url
      runner = rig.runner(egress: checked)
      runner.tick # primed
      rig.rows(2)
      wait = Time::Span.zero
      lines = logged { wait = runner.tick }.select { |e| e.severity >= Log::Severity::Warn }
      {wait, checked.posts.size, lines.map(&.severity)}.should eq({300.seconds, 0, [Log::Severity::Warn]})
      lines.map { |e| "#{e.message} #{e.exception.try(&.message)}" }.join.should_not match(/example\.com|#{TOKEN}|\/in\b/)
    end
  end
end

private def built(egress : Api::Notifications::Egress) : Api::Server
  authenticator = Api::Authenticators.new([Api::BearerTokens.new([Api::BearerTokens.hash(ApiSpec::TOKEN)])] of Api::Authenticator)
  {% if Api::Server.methods.any? { |m| m.name == "initialize" && m.args.any? { |a| a.name == "siem_egress" } } %}
    Api::Server.new(authenticator, {"joobqui" => "spec"}, ApiSpec.credentials, Api::StaticQueues.new({"default" => 4}), ApiSpec.store,
      audit: Api::MemoryAuditLog.new, enterprise: -> { true }, siem_egress: egress)
  {% else %}
    raise "Api::Server does not take siem_egress yet (slice 6)"
  {% end %}
end
