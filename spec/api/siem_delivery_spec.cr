require "./support"

# Slice 4 of #93 (RED): one delivery pass. Interface assumed (the Implementer follows it):
#   Siem::Streamer.new(audit : AuditLog, redis : ::Redis::PooledClient, egress : Notifications::Egress,
#     config : -> NamedTuple(url: String?, token: String?), clock : -> Time, owner : String)
#   #pass : Symbol  :primed (cursor set to newest, nothing sent), :sent (2xx, cursor moved), :nothing (no new/settled rows,
#                   or no lease), :failed (non-2xx or any raise from Egress#post; cursor stays; #pass never raises)
#   #advance(fingerprint : String, id : Int64) : Bool  the lease-checked, forward-only cursor step (Lua) a pass uses
# Cursor: Redis `joobqui:siem:cursor` = "<fingerprint>:<id>" (fingerprint: first 16 hex of SHA-256 of the URL). `owner` is the token
# of lease `joobqui:lease:siem`; a pass sets or moves the cursor (priming too) and POSTs only while that key holds it.
private alias Api = JoobQUI::Api

private NOW      = Time.utc(2026, 11, 13, 12, 0, 0)
private CURSOR   = "joobqui:siem:cursor"
private URL      = "https://siem.example.com/ingest/path-9f3"
private TOKEN    = "tok-s3cr3t-value"
private OTHER    = "https://other.example.org/in"
private FP       = Digest::SHA256.hexdigest(URL)[0, 16]
private FP_OTHER = Digest::SHA256.hexdigest("https://other.example.org/in")[0, 16]

{% if JoobQUI::Api::Siem.has_constant?(:Streamer) %}
  private alias Subject = Api::Siem::Streamer
{% else %}
  private class Subject
    def initialize(*args)
    end

    macro method_missing(call)
      raise "JoobQUI::Api::Siem::Streamer does not exist yet (slice 4)"
    end
  end
{% end %}

private class FakeEgress < Api::Notifications::Egress
  getter posts = [] of {url: String, body: String, headers: HTTP::Headers}
  property failure : Exception?

  def post(url : String, body : String, headers : HTTP::Headers) : Int32
    @posts << {url: url, body: body, headers: headers}
    raise @failure.not_nil! if @failure
    200
  end
end

private def ids(body : String)
  body.lines.map { |line| JSON.parse(line)["id"].as_i64 }
end

private class Rig
  getter audit = Api::MemoryAuditLog.new
  getter egress = FakeEgress.new
  getter redis : ::Redis::PooledClient = ApiSpec.store.redis
  property now = NOW
  property url : String? = URL

  def streamer : Subject
    @streamer ||= Subject.new(@audit, @redis, @egress, -> { {url: @url, token: TOKEN} }, -> { @now }, "me")
  end

  def hold(owner : String = "me") : self
    JoobQUI::Lease.new(@redis, "siem", 30.seconds, owner).acquire.should be_true
    self
  end

  def rows(count : Int32, at : Time = NOW - 1.hour) : Nil
    count.times { |i| @audit.write(Api::AuditEvent.new(0_i64, at.to_unix_ms, "ada", "admin", "::1", "token.create", "t#{i}", nil, "success", "r")) }
  end
end

describe "one SIEM delivery pass" do
  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    ApiSpec.reset
  end

  it "primes the cursor to the newest id without a backlog, then sends the two new rows as one NDJSON body" do
    rig = Rig.new.hold
    rig.rows(3)
    {rig.streamer.pass, rig.redis.get(CURSOR), rig.egress.posts.size}.should eq({:primed, "#{FP}:3", 0})
    rig.rows(2)
    rig.streamer.pass.should eq(:sent)
    post = rig.egress.posts.first
    {rig.egress.posts.size, post[:url], ids(post[:body])}.should eq({1, URL, [4_i64, 5_i64]})
    post[:body].should eq(Api::Siem::Ndjson.render(rig.audit.events.last(2)))
    {post[:headers]["Authorization"], post[:headers]["Content-Type"]}.should eq({"Bearer #{TOKEN}", "application/x-ndjson"})
    {rig.redis.get(CURSOR), rig.streamer.pass, rig.egress.posts.size}.should eq({"#{FP}:5", :nothing, 1})
  end

  it "holds back a row younger than SETTLE behind a gap until it has settled" do
    rig = Rig.new.hold
    rig.streamer.pass.should eq(:primed) # empty log: cursor 0
    rig.rows(2, NOW - 1.minute)
    rig.rows(1, NOW - 1.second) # id 3; id 2 then vanishes: a gap before a young row
    rig.audit.events.delete_at(1)
    rig.streamer.pass.should eq(:sent)
    {ids(rig.egress.posts.last[:body]), rig.redis.get(CURSOR)}.should eq({[1_i64], "#{FP}:1"})
    rig.now = NOW + 11.seconds
    rig.streamer.pass.should eq(:sent)
    ids(rig.egress.posts.last[:body]).should eq([3_i64])
  end

  it "keeps the cursor on a 500 or an unreachable destination and resends the same two lines later" do
    rig = Rig.new.hold
    rig.streamer.pass
    rig.rows(2)
    rig.egress.failure = Api::Notifications::DeliveryFailed.new("The destination answered 500", retry: true, http_status: 500)
    rig.streamer.pass.should eq(:failed)
    rig.egress.failure = Api::Notifications::DeliveryFailed.new("The destination could not be reached (ConnectError)", retry: true)
    {rig.streamer.pass, rig.redis.get(CURSOR)}.should eq({:failed, "#{FP}:0"})
    rig.egress.failure = nil
    rig.streamer.pass.should eq(:sent)
    bodies = rig.egress.posts.map { |p| p[:body] }
    {bodies.size, bodies.uniq.size, ids(bodies.last), rig.redis.get(CURSOR)}.should eq({3, 1, [1_i64, 2_i64], "#{FP}:2"})
  end

  it "resets the cursor to newest when the URL changes: the backlog does not go to the new destination" do
    rig = Rig.new.hold
    rig.rows(1)
    rig.streamer.pass
    rig.rows(2)
    rig.streamer.pass.should eq(:sent)
    rig.rows(2)
    rig.url = "https://other.example.org/in"
    {rig.streamer.pass, rig.redis.get(CURSOR), rig.egress.posts.size}.should eq({:primed, "#{FP_OTHER}:5", 1})
  end

  it "moves the cursor only while the siem lease holds this owner's token" do
    rig = Rig.new.hold("someone-else")
    rig.rows(2)
    rig.streamer.pass.should_not eq(:sent)
    rig.redis.get(CURSOR).should be_nil # not even primed
    rig.redis.set(CURSOR, "#{FP}:1")
    rig.streamer.pass.should_not eq(:sent)
    rig.streamer.advance(FP, 2_i64).should be_false
    {rig.redis.get(CURSOR), rig.egress.posts.size}.should eq({"#{FP}:1", 0})
  end

  it "never moves the cursor backwards, or under another fingerprint" do
    rig = Rig.new.hold
    rig.redis.set(CURSOR, "#{FP}:5")
    [3_i64, 5_i64].each { |id| rig.streamer.advance(FP, id).should be_false }
    rig.streamer.advance(FP_OTHER, 9_i64).should be_false
    rig.redis.get(CURSOR).should eq("#{FP}:5")
    rig.streamer.advance(FP, 7_i64).should be_true
    rig.redis.get(CURSOR).should eq("#{FP}:7")
  end

  it "keeps the token and the destination out of the logs and exception messages of a failed pass" do
    logs = Log::MemoryBackend.new
    Log.setup("*", :debug, logs)
    begin
      rig = Rig.new.hold
      rig.streamer.pass
      rig.rows(2)
      [Api::Notifications::DeliveryFailed.new("answered 500", retry: true, http_status: 500), Exception.new("POST #{URL} with Bearer #{TOKEN}")].each do |failure|
        rig.egress.failure = failure
        rig.streamer.pass.should eq(:failed)
      end
      text = logs.entries.map { |e| "#{e.message} #{e.exception.try(&.message)} #{e.data}" }.join("\n")
      [TOKEN, "siem.example.com", "path-9f3"].each { |secret| text.should_not contain(secret) }
    ensure
      logs.entries.clear
      Log.setup("*", :info, Log::IOBackend.new)
    end
  end
end
