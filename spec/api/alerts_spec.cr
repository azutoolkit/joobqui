require "./alerts_support"

private alias Alerting = JoobQPro::Alerting

private def metrics(**values) : Hash(String, Float64 | Int64 | String)
  result = {} of String => Float64 | Int64 | String
  values.each { |name, value| result[name.to_s] = value }
  result
end

private RULE = {name: "Too many errors", metric: "error_rate_trend", operator: "greater_than", threshold: 5.0, severity: "critical", duration_seconds: 0}

describe "JOOBQUI_ALERT_NOTIFICATIONS" do
  it "turns notifications off for off, false, 0, no and disabled in any case, and leaves them on otherwise" do
    ["off", "OFF", " False ", "0", "No", "disabled", "Disabled"].each { |v| JoobQUI::Api::Server.notifications_off?(v).should(be_true, v) }
    [nil, "", "on", "true", "1", "yes", "enabled"].each { |v| JoobQUI::Api::Server.notifications_off?(v).should(be_false, v.to_s) }
  end
end

describe "alerts API" do
  built = AlertSpec.build
  server = built.server
  manager = built.alerts

  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    ApiSpec.reset
    built = AlertSpec.build
    server = built.server
    manager = built.alerts
  end

  it "lists the library's rules, marked as built in" do
    rules = ApiSpec.get("/api/v1/alerts/rules", on: server)["items"].as_a

    rules.size.should eq(8)
    rules.all? { |r| r["builtin"].as_bool }.should be_true
    high = rules.find! { |r| r["name"].as_s == "High Error Rate" }
    high["metric"].as_s.should eq("error_rate_trend")
    high["operator"].as_s.should eq("greater_than")
    high["severity"].as_s.should eq("warning")
    high["duration_seconds"].as_i.should eq(300)
    high["queue"].raw.should be_nil
  end

  it "describes the metrics, operators and severities a rule may use" do
    options = ApiSpec.get("/api/v1/alerts/options", on: server)

    options["metrics"].as_a.map { |m| m["id"].as_s }.should contain("error_rate_trend")
    options["operators"].as_a.map { |m| m["id"].as_s }.should eq(%w[greater_than greater_than_or_equal less_than less_than_or_equal equal not_equal])
    options["severities"].as_a.map { |m| m["id"].as_s }.should eq(%w[info warning error critical])
  end

  it "creates, disables, enables and deletes a rule" do
    created = ApiSpec.post("/api/v1/alerts/rules", RULE, on: server)
    created.status.should eq(201)
    id = created["id"].as_s
    created["builtin"].as_bool.should be_false
    created["enabled"].as_bool.should be_true
    manager.get_rule(id).not_nil!.threshold.should eq(5.0)

    off = ApiSpec.call("PUT", "/api/v1/alerts/rules/#{id}", {enabled: false}.to_json, on: server)
    off.status.should eq(200)
    off["enabled"].as_bool.should be_false
    manager.get_rule(id).not_nil!.enabled.should be_false
    ApiSpec.call("PUT", "/api/v1/alerts/rules/#{id}", {enabled: true}.to_json, on: server)["enabled"].as_bool.should be_true

    ApiSpec.call("DELETE", "/api/v1/alerts/rules/#{id}", on: server).status.should eq(204)
    manager.get_rule(id).should be_nil
    ApiSpec.call("DELETE", "/api/v1/alerts/rules/#{id}", on: server).status.should eq(404)
    ApiSpec.call("PUT", "/api/v1/alerts/rules/nope", {enabled: true}.to_json, on: server).status.should eq(404)
  end

  it "refuses rules that could not work" do
    bad = ->(key : String, value : String | Int64 | Float64) do
      body = JSON.parse(RULE.to_json).as_h
      body[key] = JSON::Any.new(value)
      ApiSpec.post("/api/v1/alerts/rules", body, on: server)
    end

    bad.call("metric", "no_such_metric").status.should eq(422)
    bad.call("operator", "roughly").status.should eq(422)
    bad.call("severity", "apocalyptic").status.should eq(422)
    bad.call("threshold", "lots").status.should eq(422)
    bad.call("name", "").status.should eq(422)
    bad.call("name", "x" * 121).status.should eq(422)
    bad.call("duration_seconds", -1_i64).status.should eq(422)
    bad.call("duration_seconds", 10_000_000_i64).status.should eq(422)
    # The alert manager reads one set of metrics for the whole system, so a queue-scoped rule would be a lie.
    queue = bad.call("queue", "default")
    queue.status.should eq(422)
    queue["error"]["message"].as_s.should contain("whole system")
    manager.rules.size.should eq(8)
  end

  it "lets viewers read and nothing else, and operators change rules and acknowledge" do
    id = ApiSpec.post("/api/v1/alerts/rules", RULE, on: server)["id"].as_s
    manager.evaluate(metrics(error_rate_trend: 9.0))
    alert_id = manager.active_alerts.first.id

    viewer = AlertSpec.sign_in(JoobQUI::Api::Role::Viewer)
    ApiSpec.get("/api/v1/alerts", headers: viewer, on: server).status.should eq(200)
    ApiSpec.get("/api/v1/alerts/rules", headers: viewer, on: server).status.should eq(200)
    ApiSpec.get("/api/v1/alerts/active", headers: viewer, on: server).status.should eq(200)
    [
      {"POST", "/api/v1/alerts/rules", RULE.to_json},
      {"PUT", "/api/v1/alerts/rules/#{id}", {enabled: false}.to_json},
      {"DELETE", "/api/v1/alerts/rules/#{id}", nil},
      {"POST", "/api/v1/alerts/#{alert_id}/acknowledge", nil},
    ].each do |method, path, body|
      refused = ApiSpec.call(method, path, body, headers: viewer, on: server)
      refused.status.should eq(403)
      refused["error"]["code"].as_s.should eq("forbidden_role")
    end
    manager.get_rule(id).not_nil!.enabled.should be_true
    manager.active_alerts.first.status.should eq(Alerting::AlertStatus::Firing)

    operator = AlertSpec.sign_in(JoobQUI::Api::Role::Operator)
    ApiSpec.call("POST", "/api/v1/alerts/#{alert_id}/acknowledge", headers: operator, on: server).status.should eq(200)
  end

  it "shows what is firing and what is waiting, and the history once it resolves" do
    manager.rules.each { |r| manager.remove_rule(r.id) }
    ApiSpec.post("/api/v1/alerts/rules", RULE, on: server)
    ApiSpec.post("/api/v1/alerts/rules", RULE.merge({name: "Slow burn", duration_seconds: 600, severity: "warning"}), on: server)

    manager.evaluate(metrics(error_rate_trend: 9.0))
    overview = ApiSpec.get("/api/v1/alerts", on: server)
    overview["summary"]["active"].as_i.should eq(1)
    overview["summary"]["pending"].as_i.should eq(1)
    overview["summary"]["critical"].as_i.should eq(1)
    overview["active"][0]["rule_name"].as_s.should eq("Too many errors")
    overview["active"][0]["status"].as_s.should eq("firing")
    overview["active"][0]["severity"].as_s.should eq("critical")
    overview["active"][0]["current_value"].as_f.should eq(9.0)
    overview["active"][0]["acknowledged_at"].raw.should be_nil
    overview["pending"][0]["rule_name"].as_s.should eq("Slow burn")
    overview["pending"][0]["remaining_seconds"].as_f.should be > 500.0
    overview["recent"].as_a.should be_empty
    ApiSpec.get("/api/v1/alerts/active", on: server)["items"].as_a.size.should eq(1)

    manager.evaluate(metrics(error_rate_trend: 1.0))
    ApiSpec.get("/api/v1/alerts/active", on: server)["items"].as_a.should be_empty
    history = ApiSpec.get("/api/v1/alerts/history", on: server)["items"].as_a
    history.size.should eq(1)
    history[0]["status"].as_s.should eq("resolved")
    history[0]["resolved_at"].as_i64.should be >= history[0]["triggered_at"].as_i64
  end

  it "lists the newest history first, within the limit" do
    manager.rules.each { |r| manager.remove_rule(r.id) }
    ApiSpec.post("/api/v1/alerts/rules", RULE, on: server)
    3.times do
      manager.evaluate(metrics(error_rate_trend: 9.0))
      manager.evaluate(metrics(error_rate_trend: 1.0))
    end
    all = ApiSpec.get("/api/v1/alerts/history", on: server)["items"].as_a
    all.size.should eq(3)
    all.map { |a| a["triggered_at"].as_i64 }.should eq(all.map { |a| a["triggered_at"].as_i64 }.sort.reverse)
    ApiSpec.get("/api/v1/alerts/history?limit=2", on: server)["items"].as_a.size.should eq(2)
  end

  it "acknowledges an active alert as the caller, and says when there is none" do
    manager.rules.each { |r| manager.remove_rule(r.id) }
    ApiSpec.post("/api/v1/alerts/rules", RULE, on: server)
    manager.evaluate(metrics(error_rate_trend: 9.0))
    alert_id = manager.active_alerts.first.id

    acked = ApiSpec.call("POST", "/api/v1/alerts/#{alert_id}/acknowledge", on: server)
    acked.status.should eq(200)
    acked["status"].as_s.should eq("acknowledged")
    acked["acknowledged_by"].as_s.should start_with("token:")
    acked["acknowledged_at"].as_i64.should be > 0
    ApiSpec.get("/api/v1/alerts/active", on: server)["items"][0]["status"].as_s.should eq("acknowledged")

    missing = ApiSpec.call("POST", "/api/v1/alerts/not-an-alert/acknowledge", on: server)
    missing.status.should eq(404)
    missing["error"]["code"].as_s.should eq("not_found")
  end

  it "keeps the rules made through it across a restart, but not the library's own" do
    id = ApiSpec.post("/api/v1/alerts/rules", RULE, on: server)["id"].as_s
    off = ApiSpec.post("/api/v1/alerts/rules", RULE.merge({name: "Disabled one"}), on: server)["id"].as_s
    ApiSpec.call("PUT", "/api/v1/alerts/rules/#{off}", {enabled: false}.to_json, on: server)
    gone = ApiSpec.post("/api/v1/alerts/rules", RULE.merge({name: "Deleted one"}), on: server)["id"].as_s
    ApiSpec.call("DELETE", "/api/v1/alerts/rules/#{gone}", on: server)

    restarted = Alerting::AlertManager.new
    JoobQUI::Api::Resources::Alerts.new(restarted, ApiSpec.store.redis).sync

    restarted.get_rule(id).not_nil!.name.should eq("Too many errors")
    restarted.get_rule(id).not_nil!.duration.should eq(0.seconds)
    restarted.get_rule(off).not_nil!.enabled.should be_false
    restarted.get_rule(gone).should be_nil
    restarted.rules.size.should eq(8 + 2)
  end

  it "carries rules to another instance, and takes back what was deleted or switched off elsewhere" do
    other_manager = Alerting::AlertManager.new
    other_manager.rules.each { |r| other_manager.remove_rule(r.id) }
    other = JoobQUI::Api::Resources::Alerts.new(other_manager, ApiSpec.store.redis)

    id = ApiSpec.post("/api/v1/alerts/rules", RULE, on: server)["id"].as_s
    other.sync
    other_manager.get_rule(id).not_nil!.enabled.should be_true
    other_manager.evaluate(metrics(error_rate_trend: 9.0))
    other_manager.active_alerts.size.should eq(1)

    ApiSpec.call("PUT", "/api/v1/alerts/rules/#{id}", {enabled: false}.to_json, on: server)
    other.sync
    other_manager.get_rule(id).not_nil!.enabled.should be_false
    other_manager.active_alerts.should be_empty # a rule switched off does not leave its alert standing

    ApiSpec.call("PUT", "/api/v1/alerts/rules/#{id}", {enabled: true}.to_json, on: server)
    other.sync
    other_manager.evaluate(metrics(error_rate_trend: 9.0))
    other_manager.active_alerts.size.should eq(1)

    ApiSpec.call("DELETE", "/api/v1/alerts/rules/#{id}", on: server)
    other.sync
    other_manager.get_rule(id).should be_nil
    other_manager.active_alerts.should be_empty
    other.sync # and syncing again changes nothing
    other_manager.rules.should be_empty
  end

  it "clears the standing alert of a rule that is switched off" do
    id = ApiSpec.post("/api/v1/alerts/rules", RULE, on: server)["id"].as_s
    manager.evaluate(metrics(error_rate_trend: 9.0))
    manager.active_alerts.size.should eq(1)

    ApiSpec.call("PUT", "/api/v1/alerts/rules/#{id}", {enabled: false}.to_json, on: server)
    manager.active_alerts.should be_empty
  end

  it "refuses control characters in a rule's name and description" do
    ["Bad\nname", "Bad\r\nname", "tab\tname", "nul\u0000name"].each do |name|
      ApiSpec.post("/api/v1/alerts/rules", RULE.merge({name: name}), on: server).status.should eq(422)
    end
    ApiSpec.post("/api/v1/alerts/rules", RULE.merge({description: "line\nbreak"}), on: server).status.should eq(422)
    ApiSpec.post("/api/v1/alerts/rules", RULE.merge({name: "Fine — ünïcode"}), on: server).status.should eq(201)
  end

  it "refuses a duration that is present but not a whole number of seconds" do
    [JSON::Any.new("300"), JSON::Any.new(1.5), JSON::Any.new(true), JSON.parse("[1]")].each do |value|
      body = JSON.parse(RULE.to_json).as_h
      body["duration_seconds"] = value
      ApiSpec.post("/api/v1/alerts/rules", body, on: server).status.should eq(422)
    end
    body = JSON.parse(RULE.to_json).as_h
    body["duration_seconds"] = JSON::Any.new(nil)
    ApiSpec.post("/api/v1/alerts/rules", body, on: server).status.should eq(201)
  end

  it "does not offer the percentile metrics, which only the workers can measure" do
    ApiSpec.get("/api/v1/alerts/options", on: server)["metrics"].as_a.map { |m| m["id"].as_s }.none?(&.includes?("_p99")).should be_true
    ApiSpec.post("/api/v1/alerts/rules", RULE.merge({metric: "wait_time_p99"}), on: server).status.should eq(422)
  end

  describe "retiring a firing rule" do
    receiver = AlertSpec::Receiver.new
    after_all { receiver.close }

    # A manager whose events go to a Slack-style receiver, as in a running server.
    wired = -> do
      egress = AlertSpec::Notify::Egress.new(true, ->(host : String) { AlertSpec::Notify::Egress.resolve(host) })
      b = AlertSpec.build(egress)
      b.channels.create(AlertSpec::Notify::Destination.new("hook", AlertSpec::Notify::Kind::Slack, url: receiver.url))
      send = AlertSpec.fast_dispatcher(b.channels, egress)
      notifier = AlertSpec::Notify::AlertNotifier.new(send)
      b.alerts.add_handler(notifier)
      {b, send, notifier}
    end
    texts = -> { receiver.hits.map { |h| JSON.parse(h.body)["text"].as_s } }
    settle = ->(send : AlertSpec::Notify::Dispatcher, notifier : AlertSpec::Notify::AlertNotifier, handled : Int32) do
      AlertSpec.wait_for { notifier.handled.get >= handled }.should be_true
      send.wait_idle.should be_true
    end

    before_each { receiver.hits.clear }

    it "announces the resolution and keeps the alert in history when its rule is deleted" do
      b, send, notifier = wired.call
      id = ApiSpec.post("/api/v1/alerts/rules", RULE, on: b.server)["id"].as_s
      b.alerts.evaluate(metrics(error_rate_trend: 9.0))
      settle.call(send, notifier, 1)

      ApiSpec.call("DELETE", "/api/v1/alerts/rules/#{id}", on: b.server).status.should eq(204)
      settle.call(send, notifier, 2)

      texts.call.map(&.[](0, 10)).should eq(["[CRITICAL]", "[RESOLVED]"])
      b.alerts.active_alerts.should be_empty
      history = ApiSpec.get("/api/v1/alerts/history", on: b.server)["items"].as_a
      history.size.should eq(1)
      history[0]["status"].as_s.should eq("resolved")
    end

    it "announces the resolution when the rule is switched off" do
      b, send, notifier = wired.call
      id = ApiSpec.post("/api/v1/alerts/rules", RULE, on: b.server)["id"].as_s
      b.alerts.evaluate(metrics(error_rate_trend: 9.0))
      settle.call(send, notifier, 1)

      ApiSpec.call("PUT", "/api/v1/alerts/rules/#{id}", {enabled: false}.to_json, on: b.server).status.should eq(200)
      settle.call(send, notifier, 2)

      texts.call.last.should start_with("[RESOLVED]")
      b.alerts.active_alerts.should be_empty
      b.alerts.alert_history.size.should eq(1)
    end

    it "announces the resolution when a sync takes the rule away" do
      b, send, notifier = wired.call
      b.alerts.rules.each { |r| b.alerts.remove_rule(r.id) }
      resource = JoobQUI::Api::Resources::Alerts.new(b.alerts, ApiSpec.store.redis)
      writer = AlertSpec.build
      id = ApiSpec.post("/api/v1/alerts/rules", RULE, on: writer.server)["id"].as_s
      resource.sync
      b.alerts.evaluate(metrics(error_rate_trend: 9.0))
      settle.call(send, notifier, 1)

      ApiSpec.call("DELETE", "/api/v1/alerts/rules/#{id}", on: writer.server)
      resource.sync
      settle.call(send, notifier, 2)

      texts.call.last.should start_with("[RESOLVED]")
      b.alerts.get_rule(id).should be_nil
      b.alerts.alert_history.size.should eq(1)
    end

    it "sends nothing for a rule that was not firing" do
      b, send, notifier = wired.call
      id = ApiSpec.post("/api/v1/alerts/rules", RULE, on: b.server)["id"].as_s
      ApiSpec.call("DELETE", "/api/v1/alerts/rules/#{id}", on: b.server)
      send.wait_idle.should be_true
      notifier.handled.get.should eq(0)
      receiver.hits.should be_empty
    end
  end

  it "needs a sign-in" do
    ApiSpec.get("/api/v1/alerts", headers: {} of String => String, on: server).status.should eq(401)
  end
end
