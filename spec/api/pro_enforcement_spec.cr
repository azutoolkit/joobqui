require "./access_support"

# Workstream D2: Core boots and serves non-workflow jobs with no Pro licence; Pro-backed routes answer 402
# pro_required; /capabilities reports Pro availability; and the control-plane issuer mints keys without holding one.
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

  it "starts a workflow with a valid Pro licence" do
    server = AccessSpec.server # licensed by default (ProLicense.install at suite start)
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
