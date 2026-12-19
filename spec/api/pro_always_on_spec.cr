require "./access_support"

# JoobQ Pro is part of the `joobq` shard from 0.9.0 and has no licence check: a server serves workflows, schedules,
# batches and rate limits whether or not it holds a JoobQ Pro key, and nothing answers `402 pro_required`. The specs
# install no key (`Licensing::ProKeyBinding.current` is nil), so each example here runs as a server without one.
private def register_blueprint(server : JoobQUI::Api::Server, name : String) : Nil
  ApiSpec.post("/api/v1/sdk/blueprints", {name: name, sdk_language: "python", blueprint: {nodes: [{name: "a", kind: "step"}]}},
    headers: ApiSpec::HEADER, on: server).status.should eq(200)
end

describe "JoobQ Pro without a key" do
  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    AccessSpec.reset
    JoobQUI::Licensing::ProKeyBinding.current.should be_nil
  end

  it "reports pro on and never lapsed in /capabilities, with every Pro feature" do
    feats = ApiSpec.get("/api/v1/capabilities", on: AccessSpec.server).json["features"]
    feats["pro"].as_bool.should be_true
    feats["pro_lapsed"].as_bool.should be_false
    %w[workflows workflow_schedules signals latency_percentiles queue_pause dlq_bulk].each do |name|
      feats[name].as_bool.should be_true
    end
  end

  it "reports the same while it holds a key for older workers, expired or not" do
    server = AccessSpec.server
    begin
      JoobQUI::Licensing::ProKeyBinding.install("a-key-for-older-workers")
      feats = ApiSpec.get("/api/v1/capabilities", on: server).json["features"]
      feats["pro"].as_bool.should be_true
      feats["pro_lapsed"].as_bool.should be_false
    ensure
      JoobQUI::Licensing::ProKeyBinding.install(nil)
    end
  end

  it "starts a workflow" do
    server = AccessSpec.server
    # A name no blueprint (and no Crystal worker) registered has nothing for the engine to conduct.
    ApiSpec.post("/api/v1/sdk/workflows", {name: "demo-ok", input: {} of String => String},
      headers: ApiSpec::HEADER, on: server).status.should eq(422)
    register_blueprint(server, "demo-ok")
    reply = ApiSpec.post("/api/v1/sdk/workflows", {name: "demo-ok", input: {} of String => String},
      headers: ApiSpec::HEADER, on: server)
    reply.status.should eq(201)
    reply.json["id"]?.try(&.as_s?).should_not be_nil
  end

  it "describes a run and waits for its result through the SDK client reads" do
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

  it "creates a batch and answers a rate-limit check" do
    server = AccessSpec.server
    batch = ApiSpec.post("/api/v1/sdk/batches", {jobs: [{queue: "always-on-q", job_type: "T", payload: {a: 1}}]},
      headers: ApiSpec::HEADER, on: server)
    batch.status.should eq(201)
    batch.json["batch_id"]?.try(&.as_s?).should_not be_nil
    limit = ApiSpec.post("/api/v1/sdk/rate-limit", {key: "always-on-key", limit: 5, period_ms: 60_000},
      headers: ApiSpec::HEADER, on: server)
    limit.status.should eq(200)
    limit.json["allowed"].as_bool.should be_true
  end

  it "enqueues a plain job" do
    reply = ApiSpec.post("/api/v1/sdk/jobs", {queue: "core-q", job_type: "T", payload: {a: 1}},
      headers: ApiSpec::HEADER, on: AccessSpec.server)
    reply.status.should eq(201)
    reply.json["jid"]?.try(&.as_s?).should_not be_nil
  end

  it "answers no route with 402 pro_required" do
    server = AccessSpec.server
    replies = [
      ApiSpec.post("/api/v1/sdk/schedules", {name: "nightly", kind: "workflow", workflow: "demo", cron: "0 0 * * *"}, headers: ApiSpec::HEADER, on: server),
      ApiSpec.get("/api/v1/sdk/workflows/wf-1", headers: ApiSpec::HEADER, on: server),
      ApiSpec.get("/api/v1/sdk/workflows/wf-1/result", headers: ApiSpec::HEADER, on: server),
      ApiSpec.get("/api/v1/sdk/workflows/wf-1/history", headers: ApiSpec::HEADER, on: server),
      ApiSpec.post("/api/v1/sdk/workflows/wf-1/query", {name: "state"}, headers: ApiSpec::HEADER, on: server),
      ApiSpec.post("/api/v1/sdk/workflows/wf-1/search-attributes", {set: {tag: "x"}}, headers: ApiSpec::HEADER, on: server),
      ApiSpec.post("/api/v1/sdk/workflows/wf-1/updates", {name: "u"}, headers: ApiSpec::HEADER, on: server),
      ApiSpec.get("/api/v1/sdk/batches/no-such-batch", headers: ApiSpec::HEADER, on: server),
      ApiSpec.get("/api/v1/workflows", headers: ApiSpec::HEADER, on: server),
    ]
    replies.each do |reply|
      reply.status.should_not eq(402)
      reply.body.should_not contain("pro_required")
    end
  end
end
