require "./alerts_support"

private RULE = {name: "Too many errors", metric: "error_rate_trend", operator: "greater_than", threshold: 5.0, severity: "critical", duration_seconds: 0}
private URL  = "https://hooks.slack.com/services/T000/B000/xoxb-very-secret-token"

describe "auditing alerts and notification channels" do
  built = AlertSpec.build
  rows = -> { built.audit.events.map { |e| {e.action, e.target, e.detail, e.outcome} } }

  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    ApiSpec.reset
    built = AlertSpec.build
  end

  it "records rule changes and acknowledgements by name, never as a bare path" do
    id = ApiSpec.post("/api/v1/alerts/rules", RULE, on: built.server)["id"].as_s
    ApiSpec.call("PUT", "/api/v1/alerts/rules/#{id}", {enabled: false}.to_json, on: built.server)
    ApiSpec.call("PUT", "/api/v1/alerts/rules/#{id}", {enabled: true}.to_json, on: built.server)
    built.alerts.evaluate({"error_rate_trend" => 9.0} of String => Float64 | Int64 | String)
    alert_id = built.alerts.active_alerts.first.id
    ApiSpec.call("POST", "/api/v1/alerts/#{alert_id}/acknowledge", on: built.server)
    ApiSpec.call("DELETE", "/api/v1/alerts/rules/#{id}", on: built.server)

    rows.call.should eq([
      {"alert.rule.create", "Too many errors", "error_rate_trend", "success"},
      {"alert.rule.disable", "Too many errors", nil, "success"},
      {"alert.rule.enable", "Too many errors", nil, "success"},
      {"alert.acknowledge", "Too many errors", nil, "success"},
      {"alert.rule.delete", "Too many errors", "was firing", "success"},
    ])
  end

  it "records a refused rule as a failure, and a viewer's attempt as denied" do
    ApiSpec.post("/api/v1/alerts/rules", RULE.merge({metric: "nope"}), on: built.server)
    viewer = AlertSpec.sign_in(JoobQUI::Api::Role::Viewer)
    ApiSpec.post("/api/v1/alerts/rules", RULE, headers: viewer, on: built.server)

    rows.call.map(&.last).should eq(["failure", "denied"])
  end

  it "writes an intent row before it creates, changes or deletes a channel, and keeps URLs and keys out of the log" do
    admin = AlertSpec.sign_in(JoobQUI::Api::Role::Admin)
    id = ApiSpec.post("/api/v1/notification-channels", {name: "ops", kind: "slack", url: URL, secret: "hunter2-key"}, headers: admin, on: built.server)["id"].as_i64
    ApiSpec.call("PUT", "/api/v1/notification-channels/#{id}", {url: URL + "2", secret: "rotated-key", enabled: false}.to_json, headers: admin, on: built.server)
    ApiSpec.call("DELETE", "/api/v1/notification-channels/#{id}", headers: admin, on: built.server)

    built.audit.events.map { |e| {e.action, e.outcome} }.should eq([
      {"channel.create", "pending"}, {"channel.create", "success"},
      {"channel.update", "pending"}, {"channel.update", "success"},
      {"channel.delete", "pending"}, {"channel.delete", "success"},
    ])
    built.audit.events.map(&.target).uniq!.should eq(["ops"])
    built.audit.events[2].detail.should eq("fields: enabled, url, secret")
    text = built.audit.events.to_json
    ["xoxb-very-secret-token", "hunter2-key", "rotated-key", "T000/B000"].each { |secret| text.should_not contain(secret) }
  end

  it "refuses to change a channel when the audit log cannot take the intent row" do
    admin = AlertSpec.sign_in(JoobQUI::Api::Role::Admin)
    built.audit.fail = true
    reply = ApiSpec.post("/api/v1/notification-channels", {name: "ops", kind: "slack", url: URL}, headers: admin, on: built.server)

    reply.status.should eq(503)
    built.channels.all.should be_empty
  end

  it "records a test send by channel name only" do
    admin = AlertSpec.sign_in(JoobQUI::Api::Role::Admin)
    id = built.channels.create(AlertSpec::Notify::Destination.new("ops", AlertSpec::Notify::Kind::Slack, url: URL)).id
    ApiSpec.post("/api/v1/notification-channels/#{id}/test", headers: admin, on: built.server)

    built.audit.events.map { |e| {e.action, e.target} }.should eq([{"channel.test", "ops"}])
  end

  it "does not accept names that carry invisible characters" do
    admin = AlertSpec.sign_in(JoobQUI::Api::Role::Admin)
    ["x\u202Ey", "x​z", "x y"].each do |name|
      ApiSpec.post("/api/v1/alerts/rules", RULE.merge({name: name}), on: built.server).status.should eq(422)
      ApiSpec.post("/api/v1/notification-channels", {name: name, kind: "slack", url: URL}, headers: admin, on: built.server).status.should eq(422)
    end
  end
end
