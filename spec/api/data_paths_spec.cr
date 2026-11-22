require "./access_support"

private alias Api = JoobQUI::Api

describe "what the live stream sends" do
  wire = Api::Stream::Wire

  it "masks secrets in the data of workflow history and job events, and in error texts, also on a replay" do
    history = wire.entry("5-1", {"ts" => "1", "type" => "history.appended",
                                 "data" => {workflow_id: "w1", event: {kind: "activity.completed", result: {"password" => "hunter2", "ok" => 1}, error: "connect failed: password=hunter2"}}.to_json})
    failed = wire.entry("5-2", {"ts" => "1", "type" => "job.failed", "data" => {jid: "j1", queue: "default", error: "dsn postgres://app:s3cret@db/x token=abc123"}.to_json})

    [history, failed].each do |text|
      text.should_not contain("hunter2")
      text.should_not contain("s3cret")
      text.should_not contain("abc123")
    end
    JSON.parse(history)["data"]["event"]["result"]["ok"].as_i.should eq(1)
    JSON.parse(history)["data"]["workflow_id"].as_s.should eq("w1")
    JSON.parse(failed)["data"]["jid"].as_s.should eq("j1")
  end

  it "drops data it cannot read as JSON, and passes the events it makes itself" do
    JSON.parse(wire.entry("5-3", {"ts" => "1", "type" => "history.appended", "data" => "{not json password=x"}))["data"].raw.should be_nil
    JSON.parse(wire.entry("5-4", {"ts" => "1", "type" => "job.failed"}))["data"].raw.should be_nil
    JSON.parse(wire.local("5-5", "stream.gap", %({"missed":3})))["data"]["missed"].as_i.should eq(3)
  end
end

describe "the operator's destructive calls leave a named audit row" do
  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    AccessSpec.reset
  end

  it "says what was cleared, deleted, retried, re-driven or purged, and how many, never the jids" do
    ApiSpec.store.redis.rpush(JoobQ::Keys.queue("default"), %({"jid":"audit-1","queue":"default"}))
    ApiSpec.store.redis.rpush(JoobQ::Keys.queue("default"), %({"jid":"audit-2","queue":"default"}))

    AccessSpec.send("POST", "/api/v1/jobs/delete", {state: "waiting", queue: "default", jids: ["audit-1", "gone"]}, ApiSpec::HEADER).status.should eq(200)
    AccessSpec.send("POST", "/api/v1/dlq/redrive", {jids: ["x", "y"]}, ApiSpec::HEADER).status.should eq(200)
    AccessSpec.send("POST", "/api/v1/dlq/purge", {all: true, queue: "default"}, ApiSpec::HEADER).status.should eq(200)
    AccessSpec.send("POST", "/api/v1/queues/default/clear", nil, ApiSpec::HEADER).status.should eq(204)
    AccessSpec.send("DELETE", "/api/v1/jobs/never-existed", nil, ApiSpec::HEADER).status.should eq(404)

    rows = AccessSpec.audit.events.map { |event| {event.action, event.target, event.detail.to_s, event.outcome} }
    rows.should eq([
      {"jobs.delete", "waiting/default", "2 jids, 1 done", "success"},
      {"dlq.redrive", "dlq", "2 jids, 0 re-driven", "success"},
      {"dlq.purge", "queue default", "all, 0 removed", "success"},
      {"queue.clear", "queue default", "1 waiting job deleted (as counted just before)", "success"},
      {"jobs.delete", "job never-existed", "", "failure"},
    ])
    AccessSpec.audit.events.to_json.should_not contain("audit-1")
  end
end

describe "tokens without an owner" do
  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    AccessSpec.reset
    ENV["JOOBQUI_ALLOW_ENV_TOKEN_ADMIN"] = "true"
  end
  after_each do
    ENV.delete("JOOBQUI_ALLOW_ENV_TOKEN_ADMIN")
    ENV.delete("JOOBQUI_MFA_REQUIRED_ROLES")
  end

  it "may not be given a role that must have a second factor, because nothing could ever hold them to it" do
    ENV["JOOBQUI_MFA_REQUIRED_ROLES"] = "admin,operator"
    env_admin = {"Authorization" => "Bearer #{AccessSpec::ENV_ADMIN}"}

    refused = AccessSpec.send("POST", "/api/v1/tokens", {name: "ownerless", role: "operator"}, env_admin)
    refused.status.should eq(403)
    refused["error"]["code"].as_s.should eq("mfa_owner_required")
    AccessSpec.send("POST", "/api/v1/tokens", {name: "reader", role: "viewer"}, env_admin).status.should eq(201)
    AccessSpec.tokens.tokens.size.should eq(1)
  end
end

describe "looking a job up by jid" do
  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    ApiSpec.reset
  end

  it "is limited per client, because a miss reads up to twenty thousand entries" do
    statuses = (0..JoobQUI::Api::Resources::Jobs::LOOKUPS).map { |i| ApiSpec.get("/api/v1/jobs/nothing-#{i}").status }

    statuses.first(JoobQUI::Api::Resources::Jobs::LOOKUPS).uniq.should eq([404])
    statuses.last.should eq(429)
  end
end
