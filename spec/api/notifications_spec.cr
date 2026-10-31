require "./alerts_support"

private alias Notify = AlertSpec::Notify
private alias Alerting = JoobQPro::Alerting

SECRET_KEY = "pd-routing-key-s3cret"
TOKEN_PATH = "/hook/T000/B000/tokensecret123"

private def local_egress
  Notify::Egress.new(true, ->(host : String) { Notify::Egress.resolve(host) })
end

private def alert(severity = Alerting::AlertSeverity::Warning, rule_id = "rule-1", id : String = Random::Secure.hex(6)) : Alerting::Alert
  Alerting::Alert.new(rule_id: rule_id, rule_name: "High Error Rate", severity: severity, metric: "error_rate_trend",
    current_value: 12.5, threshold: 5.0, message: "High Error Rate: error_rate_trend is 12.5 (threshold: error_rate_trend > 5.0)", id: id)
end

private class BrokenStore < AlertSpec::Notify::MemoryChannelStore
  def all : Array(AlertSpec::Notify::Destination)
    raise "database is down"
  end
end

private def destination(kind : Notify::Kind, url : String? = nil, secret : String? = nil, email : String? = nil, enabled = true,
                        min_severity = Alerting::AlertSeverity::Info) : Notify::Destination
  Notify::Destination.new("chan-#{kind.wire}-#{Random.rand(100_000)}", kind, enabled, min_severity, email, url, secret)
end

private def dispatcher(store, mails = [] of {String, String, String})
  mailer = ->(to : String, subject : String, html : String) { mails << {to, subject, html}; nil }
  AlertSpec.fast_dispatcher(store, local_egress, mailer)
end

describe JoobQUI::Api::Notifications::Dispatcher do
  receiver = AlertSpec::Receiver.new
  store = Notify::MemoryChannelStore.new

  before_each do
    receiver.hits.clear
    receiver.statuses.clear
    store = Notify::MemoryChannelStore.new
  end

  after_all { receiver.close }

  it "sends a Slack-compatible message" do
    chan = destination(Notify::Kind::Slack, receiver.url(TOKEN_PATH))
    result = dispatcher(store).deliver(chan, "fired", alert)

    result.ok.should be_true
    result.attempts.should eq(1)
    hit = receiver.hits.first
    hit.path.should eq(TOKEN_PATH)
    hit.headers["Content-Type"].should eq("application/json")
    JSON.parse(hit.body)["text"].as_s.should eq("[WARNING] High Error Rate: High Error Rate: error_rate_trend is 12.5 (threshold: error_rate_trend &gt; 5.0)")
  end

  it "triggers and resolves a PagerDuty incident under one dedup key, with the integration key from the secret" do
    chan = destination(Notify::Kind::Pagerduty, receiver.url("/v2/enqueue"), SECRET_KEY)
    send = dispatcher(store)
    send.deliver(chan, "fired", alert(Alerting::AlertSeverity::Critical)).ok.should be_true
    send.deliver(chan, "resolved", alert).ok.should be_true

    fired, resolved = receiver.hits.map { |h| JSON.parse(h.body) }
    fired["routing_key"].as_s.should eq(SECRET_KEY)
    fired["event_action"].as_s.should eq("trigger")
    fired["payload"]["severity"].as_s.should eq("critical")
    fired["payload"]["source"].as_s.should eq("joobqui")
    resolved["event_action"].as_s.should eq("resolve")
    resolved["dedup_key"].as_s.should eq(fired["dedup_key"].as_s)
  end

  it "defaults a PagerDuty channel to PagerDuty's Events API" do
    chan = destination(Notify::Kind::Pagerduty, nil, SECRET_KEY)
    chan.target.should eq("https://events.pagerduty.com/v2/enqueue")
  end

  it "signs a webhook with the secret when there is one, and not otherwise" do
    signed = destination(Notify::Kind::Webhook, receiver.url("/signed"), "whsec")
    plain = destination(Notify::Kind::Webhook, receiver.url("/plain"))
    send = dispatcher(store)
    send.deliver(signed, "fired", alert).ok.should be_true
    send.deliver(plain, "fired", alert).ok.should be_true

    hit = receiver.hits.first
    stamp = hit.headers["X-JoobQUI-Timestamp"]
    hit.headers["X-JoobQUI-Signature"].should eq("sha256=#{OpenSSL::HMAC.hexdigest(:sha256, "whsec", "#{stamp}.#{hit.body}")}")
    body = JSON.parse(hit.body)
    body["event"].as_s.should eq("fired")
    body["alert"]["rule_name"].as_s.should eq("High Error Rate")
    body["alert"]["status"].as_s.should eq("firing")
    receiver.hits.last.headers["X-JoobQUI-Signature"]?.should be_nil
  end

  it "mails an email channel, with a subject that cannot carry a header" do
    mails = [] of {String, String, String}
    chan = destination(Notify::Kind::Email, email: "oncall@example.com")
    hostile = Alerting::Alert.new(rule_id: "r", rule_name: "x\r\nBcc: evil@example.com", severity: Alerting::AlertSeverity::Error,
      metric: "m", current_value: 1.0, threshold: 0.0, message: "<script>")
    dispatcher(store, mails).deliver(chan, "fired", hostile).ok.should be_true

    to, subject, html = mails.first
    to.should eq("oncall@example.com")
    subject.should_not contain("\n")
    subject.should_not contain("\r")
    html.should_not contain("<script>")
  end

  it "retries a failing destination with backoff and stops when it answers" do
    receiver.statuses = [500, 503, 200]
    chan = destination(Notify::Kind::Slack, receiver.url)
    result = dispatcher(store).deliver(chan, "fired", alert)

    result.ok.should be_true
    result.attempts.should eq(3)
    receiver.hits.size.should eq(3)
  end

  it "gives up after three tries, and does not retry what a retry cannot fix" do
    receiver.statuses = [500, 500, 500, 500]
    chan = destination(Notify::Kind::Slack, receiver.url)
    result = dispatcher(store).deliver(chan, "fired", alert)
    result.ok.should be_false
    result.attempts.should eq(3)
    result.status.should eq(500)
    receiver.hits.size.should eq(3)

    receiver.hits.clear
    receiver.statuses = [400, 200]
    rejected = dispatcher(store).deliver(chan, "fired", alert)
    rejected.ok.should be_false
    rejected.attempts.should eq(1)
    receiver.hits.size.should eq(1)
  end

  it "pauses between tries" do
    receiver.statuses = [500, 500, 200]
    slow = Notify::Dispatcher.new(store, local_egress, Notify::Dispatcher.no_mailer, [150.milliseconds, 150.milliseconds])
    started = Time.instant
    slow.deliver(destination(Notify::Kind::Slack, receiver.url), "fired", alert).ok.should be_true
    (Time.instant - started).should be >= 280.milliseconds
  end

  it "does not retry a mailer that fails without saying whether it may be retried" do
    calls = 0
    chan = destination(Notify::Kind::Email, email: "a@example.com")
    flaky = ->(_to : String, _subject : String, _html : String) { calls += 1; raise "boom" }
    result = AlertSpec.fast_dispatcher(store, local_egress, flaky).deliver(chan, "fired", alert)

    result.ok.should be_false
    result.attempts.should eq(1)
    calls.should eq(1)
    result.error.to_s.should eq("boom")
  end

  it "retries a mailer that says a retry may work" do
    calls = 0
    chan = destination(Notify::Kind::Email, email: "a@example.com")
    busy = ->(_to : String, _subject : String, _html : String) { calls += 1; raise Notify::DeliveryFailed.new("450 busy", retry: true) if calls < 3; nil }
    result = AlertSpec.fast_dispatcher(store, local_egress, busy).deliver(chan, "fired", alert)

    result.ok.should be_true
    result.attempts.should eq(3)
  end

  it "tries a test send once" do
    receiver.statuses = [500, 200]
    result = dispatcher(store).test(destination(Notify::Kind::Slack, receiver.url))
    result.ok.should be_false
    result.attempts.should eq(1)
  end

  it "fails an email channel plainly when email is not configured" do
    result = AlertSpec.fast_dispatcher(store, local_egress).deliver(destination(Notify::Kind::Email, email: "a@example.com"), "fired", alert)
    result.ok.should be_false
    result.attempts.should eq(1) # nothing to retry: it is not set up
    result.error.to_s.should contain("not configured")
  end

  it "does not call a destination inside the network when the policy forbids it, even if it was stored" do
    chan = destination(Notify::Kind::Slack, receiver.url)
    strict = Notify::Egress.new(false, ->(host : String) { Notify::Egress.resolve(host) })
    result = AlertSpec.fast_dispatcher(store, strict).deliver(chan, "fired", alert)

    result.ok.should be_false
    result.attempts.should eq(1)
    result.error.to_s.should contain("https")
    receiver.hits.should be_empty
  end

  it "keeps URLs, tokens and keys out of its logs and results, whatever fails" do
    chan = destination(Notify::Kind::Pagerduty, receiver.url(TOKEN_PATH), SECRET_KEY)
    refused = destination(Notify::Kind::Webhook, "https://10.0.0.5#{TOKEN_PATH}?key=#{SECRET_KEY}", SECRET_KEY)
    unreachable_receiver = AlertSpec::Receiver.new
    dead_url = unreachable_receiver.url(TOKEN_PATH)
    unreachable_receiver.close
    unreachable = destination(Notify::Kind::Slack, dead_url, SECRET_KEY)
    results = [] of Notify::Delivery

    logs = Log::MemoryBackend.new
    Log.builder.bind("joobqui.alerts.notify", Log::Severity::Debug, logs)
    begin
      receiver.statuses = [500, 500, 500, 500]
      results << dispatcher(store).deliver(chan, "fired", alert)
      results << AlertSpec.fast_dispatcher(store, Notify::Egress.new(false, ->(host : String) { Notify::Egress.resolve(host) })).deliver(refused, "fired", alert)
      results << dispatcher(store).deliver(unreachable, "fired", alert)
      results << dispatcher(store).test(chan)

      logs.entries.should_not be_empty
      text = logs.entries.map { |e| "#{e.message} #{e.exception.try(&.message)}" }.join("\n") + results.map(&.error.to_s).join("\n")
      [SECRET_KEY, "tokensecret123", "T000/B000", "127.0.0.1:#{receiver.port}"].each do |secret|
        text.should_not contain(secret)
      end
    ensure
      logs.entries.clear
    end
    results.none?(&.ok).should be_true
  end

  describe "choosing channels" do
    it "sends to enabled channels at or above their minimum severity" do
      store.create(destination(Notify::Kind::Slack, receiver.url("/all")))
      store.create(destination(Notify::Kind::Slack, receiver.url("/errors"), min_severity: Alerting::AlertSeverity::Error))
      store.create(destination(Notify::Kind::Slack, receiver.url("/off"), enabled: false))
      send = dispatcher(store)

      send.notify("fired", alert(Alerting::AlertSeverity::Warning, "a"))
      send.wait_idle.should be_true
      receiver.hits.map(&.path).should eq(["/all"])

      send.notify("fired", alert(Alerting::AlertSeverity::Critical, "b"))
      send.wait_idle.should be_true
      receiver.hits.map(&.path).sort.should eq(["/all", "/all", "/errors"])
    end

    it "sends one alert's event once, however often the manager reports it" do
      store.create(destination(Notify::Kind::Slack, receiver.url))
      send = dispatcher(store)
      one = alert
      3.times { send.notify("fired", one) }
      send.notify("resolved", one)

      send.wait_idle.should be_true
      receiver.hits.size.should eq(2)
    end

    it "sends a re-fire, because it is a new alert, however soon after the last one" do
      pending!("Redis not reachable") unless ApiSpec.redis_up?
      ApiSpec.reset
      store.create(destination(Notify::Kind::Slack, receiver.url))
      send = AlertSpec.fast_dispatcher(store, local_egress, redis: ApiSpec.store.redis)

      send.notify("fired", alert(rule_id: "same-rule", id: "first"))
      send.notify("resolved", alert(rule_id: "same-rule", id: "first"))
      send.notify("fired", alert(rule_id: "same-rule", id: "second"))
      send.wait_idle.should be_true

      receiver.hits.map { |h| JSON.parse(h.body)["text"].as_s[/\A\[(\w+)\]/, 1] }.should eq(["WARNING", "RESOLVED", "WARNING"])
    end

    it "does not send the same alert's event twice from two dispatchers sharing Redis" do
      pending!("Redis not reachable") unless ApiSpec.redis_up?
      ApiSpec.reset
      store.create(destination(Notify::Kind::Slack, receiver.url))
      first = AlertSpec.fast_dispatcher(store, local_egress, redis: ApiSpec.store.redis)
      second = AlertSpec.fast_dispatcher(store, local_egress, redis: ApiSpec.store.redis)
      first.notify("fired", alert(id: "one"))
      second.notify("fired", alert(id: "one"))
      first.wait_idle.should be_true
      second.wait_idle.should be_true

      receiver.hits.size.should eq(1)
    end

    it "does not use up an alert's event when there is no channel to send it to yet" do
      pending!("Redis not reachable") unless ApiSpec.redis_up?
      ApiSpec.reset
      send = AlertSpec.fast_dispatcher(store, local_egress, redis: ApiSpec.store.redis)
      one = alert(id: "early")
      send.notify("fired", one) # nobody listens yet
      send.wait_idle.should be_true
      receiver.hits.should be_empty

      store.create(destination(Notify::Kind::Slack, receiver.url))
      send.notify("fired", one)
      send.wait_idle.should be_true
      receiver.hits.size.should eq(1)
    end

    it "says plainly in the log when the channels cannot be read" do
      broken = BrokenStore.new
      logs = Log::MemoryBackend.new
      Log.builder.bind("joobqui.alerts.notify", Log::Severity::Debug, logs)
      begin
        AlertSpec.fast_dispatcher(broken, local_egress).notify("fired", alert)
        logs.entries.map(&.message).join.should contain("Could not read the notification channels")
      ensure
        logs.entries.clear
      end
    end

    it "still sends when Redis is down" do
      store.create(destination(Notify::Kind::Slack, receiver.url))
      down = ::Redis::PooledClient.new(host: "localhost", port: 1, pool_size: 1, pool_timeout: 0.1)
      send = AlertSpec.fast_dispatcher(store, local_egress, redis: down)
      send.notify("fired", alert)

      send.wait_idle.should be_true
      receiver.hits.size.should eq(1)
    end
  end

  describe "what goes into a message" do
    it "tells Slack to read a rule name as text, not as a mention or a link" do
      chan = destination(Notify::Kind::Slack, receiver.url)
      pushy = Alerting::Alert.new(rule_id: "r", rule_name: "<!channel> <@U123> <https://evil.example|click> & co", severity: Alerting::AlertSeverity::Warning,
        metric: "m", current_value: 1.0, threshold: 0.0, message: "x")
      dispatcher(store).deliver(chan, "fired", pushy).ok.should be_true

      text = JSON.parse(receiver.hits.first.body)["text"].as_s
      text.should_not contain("<")
      text.should_not contain(">")
      text.should contain("&lt;!channel&gt; &lt;@U123&gt; &lt;https://evil.example|click&gt; &amp; co")
    end

    it "names the delivery so a receiver can drop repeats" do
      chan = destination(Notify::Kind::Webhook, receiver.url, "whsec")
      dispatcher(store).deliver(chan, "fired", alert(id: "abc")).ok.should be_true
      dispatcher(store).deliver(chan, "resolved", alert(id: "abc")).ok.should be_true

      receiver.hits.map { |h| h.headers["X-JoobQUI-Delivery"] }.should eq(["fired:abc", "resolved:abc"])
    end

    it "keeps line breaks in a rule's name out of the mail's subject and body" do
      mails = [] of {String, String, String}
      chan = destination(Notify::Kind::Email, email: "oncall@example.com")
      crlf = Alerting::Alert.new(rule_id: "r", rule_name: "x\r\n.\r\nMAIL FROM:<evil@example.com>", severity: Alerting::AlertSeverity::Error,
        metric: "m\r\nBcc: v@example.com", current_value: 1.0, threshold: 0.0, message: "a\r\n.\r\nb")
      dispatcher(store, mails).deliver(chan, "fired", crlf).ok.should be_true

      _, subject, html = mails.first
      [subject, html].each do |text|
        text.should_not contain("\r")
        text.should_not contain("\n")
      end
    end

    it "does not print a channel's URL or key when it is inspected or interpolated" do
      chan = destination(Notify::Kind::Webhook, "https://example.com/in/tokensecret123", "whsec_value")
      [chan.inspect, chan.to_s, "#{chan}", [chan].inspect, chan.pretty_inspect].each do |text|
        text.should_not contain("tokensecret123")
        text.should_not contain("whsec_value")
      end
    end
  end

  describe "fed by the alert manager" do
    it "notifies when an alert fires and when it resolves, and not when it is acknowledged" do
      store.create(destination(Notify::Kind::Slack, receiver.url))
      manager = Alerting::AlertManager.new
      manager.rules.each { |rule| manager.remove_rule(rule.id) }
      send = dispatcher(store)
      notifier = Notify::AlertNotifier.new(send)
      manager.add_handler(notifier)
      manager.add_rule(Alerting::AlertRule.new(name: "Too many errors", metric: "error_rate_trend", operator: Alerting::AlertOperator::GreaterThan, threshold: 5.0))
      # The manager runs its handlers in fibers of their own: wait for each to be handed its event, then for the sends.
      settle = ->(handled : Int32) do
        AlertSpec.wait_for { notifier.handled.get >= handled }.should be_true
        send.wait_idle.should be_true
      end

      manager.evaluate({"error_rate_trend" => 9.0} of String => Float64 | Int64 | String)
      settle.call(1)
      JSON.parse(receiver.hits[0].body)["text"].as_s.should start_with("[WARNING] Too many errors")

      manager.acknowledge_alert(manager.active_alerts.first.id, "ada")
      manager.evaluate({"error_rate_trend" => 9.5} of String => Float64 | Int64 | String) # still firing: nothing new
      Fiber.yield
      send.wait_idle.should be_true
      receiver.hits.size.should eq(1)
      notifier.handled.get.should eq(1)

      manager.evaluate({"error_rate_trend" => 1.0} of String => Float64 | Int64 | String)
      settle.call(2)
      JSON.parse(receiver.hits[1].body)["text"].as_s.should start_with("[RESOLVED] Too many errors")

      # fire, resolve, fire again at once: three messages, none hidden
      manager.evaluate({"error_rate_trend" => 9.0} of String => Float64 | Int64 | String)
      settle.call(3)
      receiver.hits.size.should eq(3)
      JSON.parse(receiver.hits[2].body)["text"].as_s.should start_with("[WARNING] Too many errors")
    end
  end
end

describe "alert notifications across instances" do
  it "sends nothing while this instance does not hold the alerts lease, and sends once it does" do
    store = Notify::MemoryChannelStore.new
    store.create(destination(Notify::Kind::Email, email: "ops@example.com"))
    mails = [] of {String, String, String}
    mailer = ->(to : String, subject : String, html : String) { mails << {to, subject, html}; nil }
    leading = false
    send = Notify::Dispatcher.new(store, local_egress, mailer, [5.milliseconds], nil, -> { leading })

    send.notify("fired", alert(id: "one"))
    send.wait_idle.should be_true
    mails.should be_empty

    leading = true
    send.notify("fired", alert(id: "one")) # not remembered as sent while it was a follower
    send.wait_idle.should be_true
    mails.size.should eq(1)

    leading = false
    send.notify("fired", alert(id: "two"))
    send.wait_idle.should be_true
    mails.size.should eq(1)
  end
end
