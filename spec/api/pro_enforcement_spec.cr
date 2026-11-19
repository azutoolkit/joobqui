require "./access_support"

# Workstream D2: Core boots and serves non-workflow jobs with no Pro licence; Pro-backed routes answer 402
# pro_required; /capabilities reports Pro availability; and the control-plane issuer mints keys without holding one.
private def register_blueprint(server : JoobQUI::Api::Server, name : String) : Nil
  ApiSpec.post("/api/v1/sdk/blueprints", {name: name, sdk_language: "python", blueprint: {nodes: [{name: "a", kind: "step"}]}},
    headers: ApiSpec::HEADER, on: server).status.should eq(200)
end

# A handler that fails with what it was given, to put an exception through the API's rescuer.
private class RaisingHandler
  include HTTP::Handler

  def initialize(@error : Exception)
  end

  def call(context : HTTP::Server::Context)
    raise @error
  end
end

# What the API's rescuer writes for an exception raised under it: {status, error object}.
private def rescued(error : Exception) : {Int32, JSON::Any}
  io = IO::Memory.new
  context = HTTP::Server::Context.new(HTTP::Request.new("GET", "/api/v1/workflows"), HTTP::Server::Response.new(io))
  rescuer = JoobQUI::Api::Rescuer.new
  rescuer.next = RaisingHandler.new(error)
  rescuer.call(context)
  context.response.close
  io.rewind
  response = HTTP::Client::Response.from_io(io)
  {response.status_code, JSON.parse(response.body)["error"]}
end

describe "Pro enforcement (workstream D2)" do
  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    AccessSpec.reset
  end

  after_each { ProLicense.install } # leave the suite licensed for the next example

  it "boots Core and enqueues a non-workflow job with no Pro licence" do
    ProLicense.without do
      JoobQPro::Licensing.licensed?.should be_false
      server = AccessSpec.server # builds with no workflow engine; must not raise
      reply = ApiSpec.post("/api/v1/sdk/jobs", {queue: "core-q", job_type: "T", payload: {a: 1}},
        headers: ApiSpec::HEADER, on: server)
      reply.status.should eq(201)
      reply.json["jid"]?.try(&.as_s?).should_not be_nil
    end
  end

  it "answers 402 pro_required when starting a workflow with no Pro licence" do
    ProLicense.without do
      server = AccessSpec.server
      reply = ApiSpec.post("/api/v1/sdk/workflows", {name: "demo", input: {} of String => String},
        headers: ApiSpec::HEADER, on: server)
      reply.status.should eq(402)
      reply.json["error"]["code"].as_s.should eq("pro_required")
    end
  end

  it "answers 402 pro_required when registering a workflow schedule with no Pro licence" do
    ProLicense.without do
      server = AccessSpec.server
      reply = ApiSpec.post("/api/v1/sdk/schedules",
        {name: "nightly", kind: "workflow", workflow: "demo", cron: "0 0 * * *"},
        headers: ApiSpec::HEADER, on: server)
      reply.status.should eq(402)
      reply.json["error"]["code"].as_s.should eq("pro_required")
    end
  end

  it "answers 402 pro_required on every SDK workflow client read with no Pro licence" do
    ProLicense.without do
      server = AccessSpec.server
      %w[/api/v1/sdk/workflows/wf-1 /api/v1/sdk/workflows/wf-1/result /api/v1/sdk/workflows/wf-1/history].each do |path|
        reply = ApiSpec.get(path, headers: ApiSpec::HEADER, on: server)
        reply.status.should eq(402)
        reply.json["error"]["code"].as_s.should eq("pro_required")
      end
      query = ApiSpec.post("/api/v1/sdk/workflows/wf-1/query", {name: "state"}, headers: ApiSpec::HEADER, on: server)
      query.status.should eq(402)
      upsert = ApiSpec.post("/api/v1/sdk/workflows/wf-1/search-attributes", {set: {tag: "x"}}, headers: ApiSpec::HEADER, on: server)
      upsert.status.should eq(402)
    end
  end

  it "describes a run and waits for its result through the SDK client reads with a valid Pro licence" do
    server = AccessSpec.server
    register_blueprint(server, "demo-read")
    started = ApiSpec.post("/api/v1/sdk/workflows", {name: "demo-read", input: {} of String => String},
      headers: ApiSpec::HEADER, on: server)
    id = started.json["id"].as_s

    run = ApiSpec.get("/api/v1/sdk/workflows/#{id}", headers: ApiSpec::HEADER, on: server)
    run.status.should eq(200)
    run.json["id"].as_s.should eq(id)
    run.json["name"].as_s.should eq("demo-read")
    run.json["closed"].as_bool.should eq(!{"pending", "running"}.includes?(run.json["status"].as_s))

    ApiSpec.get("/api/v1/sdk/workflows/#{id}/result?wait_ms=0", headers: ApiSpec::HEADER, on: server).status.should eq(200)
    ApiSpec.get("/api/v1/sdk/workflows/#{id}/result?wait_ms=99999", headers: ApiSpec::HEADER, on: server).status.should eq(422)
    ApiSpec.get("/api/v1/sdk/workflows/#{id}/result?wait_ms=soon", headers: ApiSpec::HEADER, on: server).status.should eq(422)
    ApiSpec.get("/api/v1/sdk/workflows/#{id}/history", headers: ApiSpec::HEADER, on: server).json["items"].as_a.should_not be_empty
    ApiSpec.post("/api/v1/sdk/workflows/#{id}/query", {name: "state"}, headers: ApiSpec::HEADER, on: server).status.should eq(200)
    ApiSpec.get("/api/v1/sdk/workflows/no-such-run", headers: ApiSpec::HEADER, on: server).status.should eq(404)
    ApiSpec.post("/api/v1/sdk/workflows/no-such-run/query", {name: "state"}, headers: ApiSpec::HEADER, on: server).status.should eq(404)
  end

  it "starts a workflow with a valid Pro licence" do
    server = AccessSpec.server # licensed by default (ProLicense.install at suite start)
    # A name no blueprint (and no Crystal worker) registered has nothing for the engine to conduct.
    ApiSpec.post("/api/v1/sdk/workflows", {name: "demo-ok", input: {} of String => String},
      headers: ApiSpec::HEADER, on: server).status.should eq(422)
    register_blueprint(server, "demo-ok")
    reply = ApiSpec.post("/api/v1/sdk/workflows", {name: "demo-ok", input: {} of String => String},
      headers: ApiSpec::HEADER, on: server)
    reply.status.should eq(201)
    reply.json["id"]?.try(&.as_s?).should_not be_nil
  end

  it "still enqueues a plain Core job with a valid Pro licence (Core is never gated)" do
    server = AccessSpec.server
    reply = ApiSpec.post("/api/v1/sdk/jobs", {queue: "core-q2", job_type: "T", payload: {a: 2}},
      headers: ApiSpec::HEADER, on: server)
    reply.status.should eq(201)
  end

  it "reports pro=false and hides workflow features in /capabilities with no Pro licence" do
    ProLicense.without do
      server = AccessSpec.server
      feats = ApiSpec.get("/api/v1/capabilities", on: server).json["features"]
      feats["pro"].as_bool.should be_false
      feats["workflows"].as_bool.should be_false
      feats["workflow_schedules"].as_bool.should be_false
      # Core features stay on.
      feats["queue_pause"].as_bool.should be_true
      feats["dlq_bulk"].as_bool.should be_true
    end
  end

  it "reports pro=true and workflow features on with a valid Pro licence" do
    server = AccessSpec.server
    feats = ApiSpec.get("/api/v1/capabilities", on: server).json["features"]
    feats["pro"].as_bool.should be_true
    feats["workflows"].as_bool.should be_true
  end

  it "lets the control-plane issuer mint a Pro key without holding a Pro licence" do
    # The portal (control plane) is the issuer; it must operate with no Pro key of its own.
    ProLicense.without do
      JoobQPro::Licensing.licensed?.should be_false
      token = JoobQUI::Licensing::ProToken.mint(subject: "org_x",
        type: JoobQUI::Licensing::ProToken::Type::Trial, tier: "trial", servers: 1,
        issued_at: Time.utc, expires_at: Time.utc + 13.days, signing_key: ProLicense::SEED, kid: ProLicense::KID)
      token.split('.').size.should eq(3)
    end
  end

  # joobq-pro 0.7.4 ends its exceptions' messages with its own code: the API's 402 keeps its wording and its own jq_code.
  describe "the rescuer's 402 for a LicenseError" do
    it "keeps a lapsed key's reason without the Pro suffix" do
      status, error = rescued(JoobQPro::ExpiredLicenseError.new("JoobQ Pro license expired 9 days ago"))
      status.should eq(402)
      error["code"].as_s.should eq("pro_required")
      error["message"].as_s.should eq("JoobQ Pro license expired 9 days ago")
    end

    it "answers a feature outside the licence as the same pro_required, with the API's own text" do
      status, error = rescued(JoobQPro::FeatureNotLicensedError.new("JoobQ Pro feature metrics is not in this license"))
      status.should eq(402)
      error["code"].as_s.should eq("pro_required")
      error["message"].as_s.should eq(JoobQUI::Api::ProRequired::DEFAULT)
      error["message"].as_s.should_not contain("[JQ-")
    end
  end

  # joobq-pro 0.6: a genuine key past its expiry and grace refuses only new Pro work.
  describe "on a lapsed Pro key" do
    it "keeps a run in flight readable and signallable, and refuses to start another with the reason" do
      licensed = AccessSpec.server
      register_blueprint(licensed, "demo-lapse")
      id = ApiSpec.post("/api/v1/sdk/workflows", {name: "demo-lapse", input: {} of String => String},
        headers: ApiSpec::HEADER, on: licensed).json["id"].as_s

      ProLicense.expired do
        JoobQPro::Licensing.licensed?.should be_false
        server = AccessSpec.server # a restart during the lapse still builds the engine client
        ApiSpec.get("/api/v1/sdk/workflows/#{id}", headers: ApiSpec::HEADER, on: server).status.should eq(200)
        ApiSpec.get("/api/v1/sdk/workflows/#{id}/history", headers: ApiSpec::HEADER, on: server).status.should eq(200)
        ApiSpec.post("/api/v1/sdk/workflows/#{id}/signal", {name: "go", payload: nil}, headers: ApiSpec::HEADER, on: server).status.should eq(200)
        ApiSpec.get("/api/v1/workflows/#{id}", headers: ApiSpec::HEADER, on: server).status.should eq(200)

        [server, licensed].each do |target| # after a restart, and in a process that was running when the key lapsed
          reply = ApiSpec.post("/api/v1/sdk/workflows", {name: "demo-lapse", input: {} of String => String},
            headers: ApiSpec::HEADER, on: target)
          reply.status.should eq(402)
          reply.json["error"]["code"].as_s.should eq("pro_required")
          reply.json["error"]["message"].as_s.should contain("expired")
          reply.json["error"]["message"].as_s.should_not contain("[JQ-")
          reply.json["error"]["jq_code"].as_s.should eq(JoobQUI::Api::ErrorCodes.jq("pro_required"))
          console = ApiSpec.post("/api/v1/workflows", {name: "demo-lapse"}, headers: ApiSpec::HEADER, on: target)
          console.status.should eq(402)
          console.json["error"]["code"].as_s.should eq("pro_required")
        end
      end
    end

    it "refuses a new workflow schedule and a new batch, and keeps rate limits working" do
      ProLicense.expired do
        server = AccessSpec.server
        schedule = ApiSpec.post("/api/v1/sdk/schedules",
          {name: "nightly-lapse", kind: "workflow", workflow: "demo", cron: "0 0 * * *"}, headers: ApiSpec::HEADER, on: server)
        schedule.status.should eq(402)
        schedule.json["error"]["message"].as_s.should contain("expired")
        batch = ApiSpec.post("/api/v1/sdk/batches", {jobs: [{queue: "q", job_type: "T", payload: {a: 1}}]},
          headers: ApiSpec::HEADER, on: server)
        batch.status.should eq(402)
        limit = ApiSpec.post("/api/v1/sdk/rate-limit", {key: "lapse-key", limit: 5, period_ms: 60_000},
          headers: ApiSpec::HEADER, on: server)
        limit.status.should eq(200)
        limit.json["allowed"].as_bool.should be_true
      end
    end

    it "says so in /capabilities and keeps the workflow pages on" do
      ProLicense.expired do
        feats = ApiSpec.get("/api/v1/capabilities", on: AccessSpec.server).json["features"]
        feats["pro"].as_bool.should be_false
        feats["pro_lapsed"].as_bool.should be_true
        feats["workflows"].as_bool.should be_true
        feats["signals"].as_bool.should be_true
        feats["latency_percentiles"].as_bool.should be_false
      end
    end

    it "shows a key that lapses, and one that is renewed, while the server runs" do
      server = AccessSpec.server
      read = -> { ApiSpec.get("/api/v1/capabilities", on: server).json["features"] }
      read.call["pro"].as_bool.should be_true
      read.call["pro_lapsed"].as_bool.should be_false
      ProLicense.expired do
        feats = read.call
        feats["pro"].as_bool.should be_false
        feats["pro_lapsed"].as_bool.should be_true
        feats["workflows"].as_bool.should be_true
        feats["latency_percentiles"].as_bool.should be_false
      end
      feats = read.call
      feats["pro"].as_bool.should be_true
      feats["pro_lapsed"].as_bool.should be_false
      feats["latency_percentiles"].as_bool.should be_true
    end

    it "keeps a server started without a key off Pro when a key arrives later (its workflow routes do not exist)" do
      server = ProLicense.without { AccessSpec.server }
      feats = ApiSpec.get("/api/v1/capabilities", on: server).json["features"]
      feats["pro"].as_bool.should be_false
      feats["pro_lapsed"].as_bool.should be_false
      feats["workflows"].as_bool.should be_false
    end

    it "is still fully licensed inside the 7-day grace" do
      ProLicense.expired(2.days) do
        feats = ApiSpec.get("/api/v1/capabilities", on: AccessSpec.server).json["features"]
        feats["pro"].as_bool.should be_true
        feats["pro_lapsed"].as_bool.should be_false
      end
    end
  end
end
