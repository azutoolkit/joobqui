require "./support"
require "csv"

describe JoobQUI::Api::Csv do
  it "puts an apostrophe before a text that would run as a formula" do
    ["=1+1", "+SUM(A1)", "-2+3", "@cmd", "\tx", "\rx", "=HYPERLINK(\"http://evil\",\"x\")"].each do |text|
      JoobQUI::Api::Csv.neutralize(text).should eq("'#{text}")
    end
    ["plain", "a=b", "", "1-2", "'=already"].each { |text| JoobQUI::Api::Csv.neutralize(text).should eq(text) }
  end

  it "neutralizes before quoting, and leaves numbers alone" do
    JoobQUI::Api::Csv.cell("=A1,B1").should eq(%("'=A1,B1"))
    JoobQUI::Api::Csv.cell(%(say "hi")).should eq(%("say ""hi"""))
    JoobQUI::Api::Csv.cell("two\nlines").should eq(%("two\nlines"))
    JoobQUI::Api::Csv.cell(-5).should eq("-5")
    JoobQUI::Api::Csv.cell(-0.5).should eq("-0.5")
    JoobQUI::Api::Csv.cell(true).should eq("true")
    JoobQUI::Api::Csv.cell(nil).should eq("")
  end
end

private def dead_job(queue : String, message : String? = nil) : String
  job = ApiSpecJob.new(queue)
  ApiSpec.store.move_to_dead_letter(job, queue)
  return job.jid.to_s unless message

  # Give the stored entry an error message, the way a failed run would.
  ApiSpec.store.redis.zrange(JoobQ::Keys::DEAD_LETTER, 0, -1).each do |member|
    next unless member.to_s.includes?(job.jid.to_s)

    parsed = JSON.parse(member.to_s).as_h.dup
    parsed["error"] = JSON.parse({message: message}.to_json)
    ApiSpec.store.redis.zrem(JoobQ::Keys::DEAD_LETTER, member.to_s)
    ApiSpec.store.redis.zadd(JoobQ::Keys::DEAD_LETTER, Time.utc.to_unix_ms, JSON::Any.new(parsed).to_json)
  end
  job.jid.to_s
end

describe "export API" do
  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    ApiSpec.reset
  end

  it "exports queues as CSV by default, as a download" do
    ApiSpec.store.enqueue(ApiSpecJob.new("default"))

    reply = ApiSpec.get("/api/v1/export/queues")

    reply.status.should eq(200)
    reply.headers["Content-Type"].should start_with("text/csv")
    reply.headers["Content-Disposition"].should match(/\Aattachment; filename="joobqui-queues-\d{8}T\d{6}Z\.csv"\z/)
    reply.headers["X-Content-Type-Options"].should eq("nosniff")
    rows = CSV.parse(reply.body)
    rows[0].should eq(JoobQUI::Api::Resources::Exports::QUEUE_COLUMNS)
    rows.map(&.first).should eq(["name", "default", "mailers"])
    rows[1][1].should eq("1") # size
  end

  it "exports queues as JSON" do
    reply = ApiSpec.get("/api/v1/export/queues?format=json")

    reply.headers["Content-Type"].should start_with("application/json")
    reply.headers["Content-Disposition"].should contain(".json")
    reply["items"].as_a.map { |q| q["name"].as_s }.should eq(["default", "mailers"])
  end

  it "rejects a format it does not know" do
    ApiSpec.get("/api/v1/export/queues?format=xml").status.should eq(422)
    ApiSpec.get("/api/v1/export/dlq?format=").status.should eq(200) # empty means the default
  end

  it "exports dead letters without their payloads, neutralizing formulas in what a failing job said" do
    dead_job("default", %(=HYPERLINK("http://evil.example","click")))
    dead_job("default", "@SUM(1)")
    dead_job("default", "Timeout, after 30s")
    dead_job("mailers")

    reply = ApiSpec.get("/api/v1/export/dlq")

    reply.headers["Content-Type"].should start_with("text/csv")
    reply.headers["X-Export-Truncated"].should eq("false")
    rows = CSV.parse(reply.body)
    rows[0].should eq(JoobQUI::Api::Resources::Exports::DEAD_COLUMNS)
    rows.size.should eq(5)
    errors = rows[1..].map { |r| r[4] }
    errors.should contain(%('=HYPERLINK("http://evil.example","click")))
    errors.should contain("'@SUM(1)")
    errors.should contain("Timeout, after 30s")
    errors.none? { |e| {'=', '+', '-', '@'}.includes?(e[0]?) }.should be_true
    reply.body.should_not contain("args")
    rows[1..].map { |r| r[5] }.uniq.should eq(["true"])
  end

  it "filters dead letters by queue and refuses an unknown queue" do
    dead_job("default")
    dead_job("mailers")

    rows = CSV.parse(ApiSpec.get("/api/v1/export/dlq?queue=mailers").body)
    rows.size.should eq(2)
    rows[1][1].should eq("mailers")
    ApiSpec.get("/api/v1/export/dlq?queue=ghost").status.should eq(404)
  end

  it "exports dead letters as JSON, and says when the export was cut short" do
    3.times { dead_job("default") }

    whole = ApiSpec.get("/api/v1/export/dlq?format=json")
    whole["items"].as_a.size.should eq(3)
    whole["truncated"].as_bool.should be_false
    whole["items"][0]["job"]["jid"]?.should_not be_nil

    cut = ApiSpec.get("/api/v1/export/dlq?format=json&limit=2")
    cut["items"].as_a.size.should eq(2)
    cut["truncated"].as_bool.should be_true
    cut.headers["X-Export-Truncated"].should eq("true")
    ApiSpec.get("/api/v1/export/dlq?limit=1").headers["X-Export-Truncated"].should eq("true")
  end

  it "cuts a JSON dead-letter export at a size limit even when the row limit is not reached" do
    big = "x" * 1_000_000
    members = Array.new(12) { |i| {jid: "big-#{i}", queue: "default", status: "Dead", args: big}.to_json }
    JoobQ::DeadLetterQueue.add(ApiSpec.store.redis, Time.utc.to_unix_ms, members)

    reply = ApiSpec.get("/api/v1/export/dlq?format=json")

    reply.headers["X-Export-Truncated"].should eq("true")
    reply["truncated"].as_bool.should be_true
    reply["items"].as_a.size.should be < 12
    reply.body.bytesize.should be <= JoobQUI::Api::Resources::Exports::MAX_BYTES + 1_000
  end

  it "cuts a CSV dead-letter export at the size limit, and cuts a long error short" do
    long = "y" * 5_000
    members = Array.new(6_000) { |i| {jid: "e-#{i}", queue: "default", status: "Dead", error: {message: long}}.to_json }
    members.each_slice(500) { |slice| JoobQ::DeadLetterQueue.add(ApiSpec.store.redis, Time.utc.to_unix_ms, slice) }

    reply = ApiSpec.get("/api/v1/export/dlq")

    reply.headers["X-Export-Truncated"].should eq("true")
    reply.body.bytesize.should be <= JoobQUI::Api::Resources::Exports::MAX_BYTES
    rows = CSV.parse(reply.body)
    rows.size.should be < 6_001
    rows[1][4].size.should eq(JoobQUI::Api::Resources::Exports::ERROR_CELL_CHARS + 1)
  end

  it "needs a signed-in caller but no more than the viewer role" do
    ApiSpec.get("/api/v1/export/queues", headers: {} of String => String).status.should eq(401)
    ApiSpec.browser.user = "vera@example.com"
    ApiSpec.browser.role = JoobQUI::Api::Role::Viewer
    ApiSpec.get("/api/v1/export/dlq", headers: {} of String => String).status.should eq(200)
  end
end
