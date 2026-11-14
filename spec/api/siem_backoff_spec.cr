require "./support"

# Slice 5 of #93 (RED). Interface assumed: Siem::Backoff.new(jitter : -> Float64 = -> { 0.0 }) (jitter -1.0..1.0 scales a wait by 1 + 0.1 * jitter); #failure(retry : Bool = true)
#   : Time::Span returns the current wait (1 s, 2, 4 ... 300 s cap; retry: false = the cap) then doubles; #success resets; #delay = the wait the next failure returns.
#   Streamer.new(..., owner, max_backlog : -> Int32 = -> { 100_000 }); #last_failure : Symbol? (nil, :retryable: 5xx/408/429/network, :permanent: Refused/other 4xx/TLS).
#   Redis `joobqui:siem:dropped` (INCRBY), hash `joobqui:siem:stats` {last_success_at RFC 3339, last_error = Api.clean(class + status, 200)}; logs: one warn per drop and per re-prime.
private alias Api = JoobQUI::Api

private NOW     = Time.utc(2026, 11, 13, 12, 0, 0)
private CURSOR  = "joobqui:siem:cursor"
private LEASE   = "joobqui:lease:siem"
private DROPPED = "joobqui:siem:dropped"
private STATS   = "joobqui:siem:stats"
private URL     = "https://siem.example.com/ingest/path-9f3"
private TOKEN   = "tok-s3cr3t-value"
private FP      = Digest::SHA256.hexdigest(URL)[0, 16]

{% if JoobQUI::Api::Siem.has_constant?(:Backoff) %}
  private alias Backoff = Api::Siem::Backoff
  private alias Subject = Api::Siem::Streamer
{% else %}
  private class Missing # compiles the file before slice 5 exists: every call fails at run time
    def initialize(*args, **opts); end
    {% for name in %w[failure success delay pass last_failure] %}def {{name.id}}(*args, **opts); raise "JoobQUI::Api::Siem::Backoff does not exist yet (slice 5)"; end;{% end %}
  end
  private alias Backoff = Missing
  private alias Subject = Missing
{% end %}

private class FakeEgress < Api::Notifications::Egress
  getter posts = [] of String
  property failure : Exception?
  property during : Proc(Nil)?

  def post(url : String, body : String, headers : HTTP::Headers) : Int32
    @posts << body
    @during.try &.call
    raise @failure.not_nil! if @failure
    200
  end
end

private def ids(body : String)
  body.lines.map { |line| JSON.parse(line)["id"].as_i64 }
end

private def logged(&) : Array(Log::Entry) # the entries the block wrote
  logs = Log::MemoryBackend.new
  Log.setup("*", :debug, logs)
  yield
  logs.entries.dup
ensure
  Log.setup("*", :info, Log::IOBackend.new)
end

private def warnings(entries : Array(Log::Entry)) : Array(String)
  entries.select(&.severity.warn?).map(&.message)
end

private class HookedAudit < Api::MemoryAuditLog
  property on_newest : Proc(Nil)?

  def newest_id : Int64
    @on_newest.try &.call
    super
  end
end

private class Rig
  getter audit = HookedAudit.new
  getter egress = FakeEgress.new
  getter redis : ::Redis::PooledClient = ApiSpec.store.redis
  property max = 100_000
  @streamers = {} of String => Subject

  def streamer(owner : String = "me") : Subject
    @streamers[owner] ||= Subject.new(@audit, @redis, @egress, -> { {url: URL, token: TOKEN} }, -> { NOW }, owner, max_backlog: -> { @max })
  end

  def hold(owner : String = "me") : self
    JoobQUI::Lease.new(@redis, "siem", 30.seconds, owner).acquire.should be_true
    self
  end

  def rows(count : Int32, target : String? = nil, at : Time = NOW - 1.hour) : Nil
    count.times { |i| @audit.write(Api::AuditEvent.new(0_i64, at.to_unix_ms, "ada", "admin", "::1", "token.create", target || "t#{i}", nil, "success", "r")) }
  end
end

describe "SIEM Backoff and backlog setting" do
  it "doubles from 1 s to a 300 s cap, starts over after a success, scales by the jitter and waits at the cap when not retryable" do
    backoff = Backoff.new
    steps = [] of Float64
    11.times { steps << backoff.failure.total_seconds }
    {backoff.delay, steps}.should eq({300.seconds, [1.0, 2.0, 4.0, 8.0, 16.0, 32.0, 64.0, 128.0, 256.0, 300.0, 300.0]})
    backoff.success
    {backoff.delay, backoff.failure}.should eq({1.second, 1.second})
    {1.0 => 1.1, -1.0 => 0.9}.each { |jitter, secs| Backoff.new(jitter: -> { jitter }).failure.total_seconds.should be_close(secs, 0.001) }
    Backoff.new.failure(retry: false).should eq(300.seconds)
  end

  it "has the JOOBQUI_SIEM_MAX_BACKLOG setting as an Audit integer from 1000 to 10 000 000, default 100000, in the database, applied on restart, and says what it drops" do
    entry = JoobQUI::Settings::Catalog["JOOBQUI_SIEM_MAX_BACKLOG"]? || fail("JOOBQUI_SIEM_MAX_BACKLOG is not in the catalogue yet (slice 5)")
    {entry.group.wire, entry.kind, entry.store, entry.apply}.should eq({"audit", JoobQUI::Settings::Kind::Int, JoobQUI::Settings::Storage::Database, JoobQUI::Settings::Apply::Restart})
    {entry.min, entry.max, entry.default, entry.help.downcase.includes?("oldest"), entry.help.downcase.includes?("unsent")}.should eq({1000_i64, 10_000_000_i64, "100000", true, true})
  end
end

describe "SIEM delivery under failure" do
  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    ApiSpec.reset
  end

  it "tells the loop whether a failed pass is retryable or permanent, and nil otherwise" do
    rig = Rig.new.hold
    rig.streamer.pass
    rig.rows(1)
    failed = Api::Notifications::DeliveryFailed
    cases = [{failed.new("x", retry: true, http_status: 500), :retryable}, {failed.new("x", retry: false, http_status: 408), :retryable},
             {failed.new("x", retry: false, http_status: 404), :permanent}, {failed.new("tls", retry: false), :permanent}, {Api::Notifications::Refused.new("no"), :permanent}]
    cases.each do |failure, kind|
      rig.egress.failure = failure
      {rig.streamer.pass, rig.streamer.last_failure}.should eq({:failed, kind})
    end
    rig.egress.failure = nil
    {rig.streamer.pass, rig.streamer.last_failure}.should eq({:sent, nil})
  end

  it "drops the oldest unsent rows above the limit, adds them to the counter and warns once without a secret" do
    rig = Rig.new.hold
    rig.max = 3
    rig.rows(5)
    rig.streamer.pass.should eq(:primed)
    rig.rows(10)
    entries = logged { rig.streamer.pass.should eq(:sent) }
    ids(rig.egress.posts.last).should eq([13_i64, 14_i64, 15_i64])
    {rig.redis.get(CURSOR), rig.redis.get(DROPPED), warnings(entries)}.should eq({"#{FP}:15", "7", ["SIEM backlog over the limit: dropped 7 events"]})
    entries.map(&.message).join.should_not match(/siem\.example|#{TOKEN}|path-9f3/)
    rig.rows(10)
    {rig.streamer.pass, rig.redis.get(DROPPED)}.should eq({:sent, "14"}) # the counter accumulates
    rig.rows(3)                                                          # exactly the limit: nothing dropped
    {rig.streamer.pass, rig.redis.get(DROPPED), rig.redis.get(CURSOR)}.should eq({:sent, "14", "#{FP}:28"})
    rig.redis.set(LEASE, "someone-else") # another owner holds the lease: nothing dropped, nothing moved
    rig.rows(10)
    {rig.streamer.pass == :sent, rig.redis.get(DROPPED), rig.redis.get(CURSOR)}.should eq({false, "14", "#{FP}:28"})
  end

  it "records last_success_at after a send and only a cleaned class and status as last_error" do
    rig = Rig.new.hold
    rig.streamer.pass
    rig.rows(2)
    rig.streamer.pass.should eq(:sent)
    rig.redis.hget(STATS, "last_success_at").should eq(NOW.to_rfc3339)
    rig.rows(1)
    rig.egress.failure = Api::Notifications::DeliveryFailed.new("SECRETBODY\u0007\r\n#{"z" * 500}", retry: false, http_status: 400)
    entries = logged { rig.streamer.pass.should eq(:failed) }
    error = rig.redis.hget(STATS, "last_error").to_s
    {error.size <= 200, error.matches?(/\p{Cc}/), error.includes?("DeliveryFailed"), error.includes?("400")}.should eq({true, false, true, true})
    (entries.map(&.message) << error).join.should_not contain("SECRETBODY")
    rig.redis.hget(STATS, "last_success_at").should eq(NOW.to_rfc3339) # a failure keeps the last success
  end

  it "cuts a batch at 1 MiB of rendered NDJSON, even for rows full of quotes, but always sends one row" do
    rig = Rig.new.hold
    rig.streamer.pass
    rig.rows(150, "\"" * 5000) # 10 KB each once escaped
    3.times { rig.streamer.pass }
    posts = rig.egress.posts
    {posts.size >= 2, posts.all? { |body| body.bytesize <= 1_048_576 }, posts.flat_map { |body| ids(body) } == (1_i64..150_i64).to_a, rig.redis.get(CURSOR)}.should eq({true, true, true, "#{FP}:150"})
    rig.rows(1, "x" * 2_097_152) # alone bigger than the cap: sent by itself
    rig.rows(1)
    2.times { rig.streamer.pass.should eq(:sent) }
    {rig.egress.posts[-2].bytesize > 1_048_576, ids(rig.egress.posts[-2]), ids(rig.egress.posts.last)}.should eq({true, [151_i64], [152_i64]})
  end

  it "re-primes a cursor above the newest id, or one that is not plain digits in an Int64, with one warning each" do
    rig = Rig.new.hold
    rig.rows(3)
    ["#{FP}:50", "#{FP}: 5", "#{FP}:+5", "#{FP}:99999999999999999999"].each do |stored|
      rig.redis.set(CURSOR, stored)
      entries = logged { rig.streamer.pass.should eq(:primed) }
      {rig.redis.get(CURSOR), warnings(entries).size, rig.egress.posts.size}.should eq({"#{FP}:3", 1, 0})
    end
  end

  it "fails the pass and keeps the cursor when the lease is lost after the POST, then the new owner resends the same body" do
    rig = Rig.new.hold
    rig.streamer.pass
    rig.rows(2)
    rig.egress.during = -> { rig.redis.set(LEASE, "other"); nil }
    entries = logged { rig.streamer.pass.should eq(:failed) }
    {rig.redis.get(CURSOR), rig.redis.hget(STATS, "last_success_at")}.should eq({"#{FP}:0", nil})
    entries.count(&.message.matches?(/resen[dt]/i)).should eq(1)
    rig.streamer("other").pass.should eq(:sent)
    {rig.egress.posts.size, rig.egress.posts.uniq.size, rig.redis.get(CURSOR)}.should eq({2, 1, "#{FP}:2"})
  end

  it "counts nothing as dropped when retention emptied the log, and only the rows that exist when it purged the oldest" do
    rig = Rig.new.hold
    rig.rows(50)
    rig.streamer.pass.should eq(:primed)
    rig.rows(199_950)
    rig.audit.purge(NOW).should eq(200_000_i64) # empty, ids keep counting
    rig.streamer.pass.should eq(:primed)
    rig.rows(1)
    entries = logged { rig.streamer.pass.should eq(:sent) }
    {ids(rig.egress.posts.last), rig.redis.get(DROPPED), warnings(entries).any?(&.includes?("dropped"))}.should eq({[200_001_i64], nil, false})

    gaps = Rig.new
    ApiSpec.reset
    gaps.hold.max = 3
    gaps.rows(5)
    gaps.streamer.pass.should eq(:primed)
    gaps.rows(4, at: NOW - 2.hours) # 6..9, purged below
    gaps.rows(6)                    # 10..15
    gaps.audit.purge(NOW - 90.minutes)
    entries = logged { gaps.streamer.pass.should eq(:sent) }
    {ids(gaps.egress.posts.last), gaps.redis.get(DROPPED), warnings(entries)}.should eq({[13_i64, 14_i64, 15_i64], "3", ["SIEM backlog over the limit: dropped 3 events"]})
  end

  it "leaves the cursor alone when a force re-prime runs after the lease passed to another owner" do
    rig = Rig.new.hold
    rig.rows(3)
    rig.redis.set(CURSOR, "#{FP}:50")
    rig.audit.on_newest = -> { rig.redis.set(LEASE, "someone-else"); nil }
    rig.streamer.pass.should_not eq(:primed)
    rig.redis.get(CURSOR).should eq("#{FP}:50")
  end

  it "does not count the same dropped rows twice when the pass fails after the drop and is retried" do
    rig = Rig.new.hold
    rig.max = 3
    rig.rows(5)
    rig.streamer.pass.should eq(:primed)
    rig.rows(10)
    rig.egress.failure = Api::Notifications::DeliveryFailed.new("x", retry: true, http_status: 503)
    rig.streamer.pass.should eq(:failed)
    {rig.redis.get(DROPPED), rig.redis.hget(STATS, "last_error_at")}.should eq({"7", NOW.to_rfc3339})
    rig.egress.failure = nil
    rig.streamer.pass.should eq(:sent)
    {rig.redis.get(DROPPED), rig.redis.get(CURSOR)}.should eq({"7", "#{FP}:15"})
  end
end
