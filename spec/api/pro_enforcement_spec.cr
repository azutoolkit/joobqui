require "./access_support"

# Workstream D2: Core boots and serves non-workflow jobs with no Pro licence; Pro-backed routes answer 402
# pro_required; /capabilities reports Pro availability; and the control-plane issuer mints keys without holding one.
private def register_blueprint(server : JoobQUI::Api::Server, name : String) : Nil
  ApiSpec.post("/api/v1/sdk/blueprints", {name: name, sdk_language: "python", blueprint: {nodes: [{name: "a", kind: "step"}]}},
    headers: ApiSpec::HEADER, on: server).status.should eq(200)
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
        type: JoobQUI::Licensing::ProToken::Type::Developer, tier: "developer", servers: 1,
        issued_at: Time.utc, expires_at: Time.utc + 30.days, signing_key: ProLicense::SEED, kid: ProLicense::KID)
      token.split('.').size.should eq(3)
    end
  end
end
