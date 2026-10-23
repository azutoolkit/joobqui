require "./alerts_support"

private alias Notify = AlertSpec::Notify

SLACK_URL = "https://hooks.slack.com/services/T000/B000/xoxb-very-secret-token"
PD_KEY    = "R0UT1NG-KEY-0123456789"
WH_SECRET = "whsec_0123456789abcdef"

private def slack(name = "ops-slack", **extra)
  {name: name, kind: "slack", url: SLACK_URL}.merge(extra)
end

private def admin
  AlertSpec.sign_in(JoobQUI::Api::Role::Admin)
end

private def post_channel(server, body)
  ApiSpec.post("/api/v1/notification-channels", body, headers: admin, on: server)
end

# Nothing may carry a credential out of the API.
private def secret_free(reply : ApiSpec::Reply, *secrets : String)
  reply.body.should_not contain("xoxb-very-secret-token")
  reply.body.should_not contain("T000/B000")
  reply.body.should_not contain("sealed")
  secrets.each { |secret| reply.body.should_not contain(secret) }
  reply.headers.to_s.should_not contain("xoxb-very-secret-token")
end

describe "notification channels API" do
  built = AlertSpec.build
  server = built.server

  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    ApiSpec.reset
    built = AlertSpec.build
    server = built.server
  end

  it "is for admins only, reading included" do
    {JoobQUI::Api::Role::Viewer, JoobQUI::Api::Role::Operator}.each do |role|
      headers = AlertSpec.sign_in(role)
      [{"GET", "/api/v1/notification-channels", nil}, {"POST", "/api/v1/notification-channels", slack.to_json},
       {"GET", "/api/v1/notification-channels/1", nil}, {"PUT", "/api/v1/notification-channels/1", "{}"},
       {"DELETE", "/api/v1/notification-channels/1", nil}, {"POST", "/api/v1/notification-channels/1/test", nil}].each do |method, path, body|
        refused = ApiSpec.call(method, path, body, headers: headers, on: server)
        refused.status.should eq(403)
        refused["error"]["code"].as_s.should eq("forbidden_role")
      end
    end
    built.channels.all.should be_empty
    ApiSpec.get("/api/v1/notification-channels", headers: admin, on: server).status.should eq(200)
  end

  it "creates a channel and answers with where it points and whether it has a key, never the URL or the key" do
    created = ApiSpec.post("/api/v1/notification-channels", slack(secret: "also-secret-1234", min_severity: "error"), headers: admin, on: server)
    created.status.should eq(201)
    secret_free(created, "also-secret-1234")
    created["name"].as_s.should eq("ops-slack")
    created["kind"].as_s.should eq("slack")
    created["enabled"].as_bool.should be_true
    created["min_severity"].as_s.should eq("error")
    created["url_host"].as_s.should eq("hooks.slack.com")
    created["has_secret"].as_bool.should be_true
    created["email"].raw.should be_nil

    stored = built.channels.find(created["id"].as_i64).not_nil!
    stored.url.should eq(SLACK_URL)
    stored.secret.should eq("also-secret-1234")
  end

  it "never returns a URL or key from any call that reads or changes a channel" do
    id = ApiSpec.post("/api/v1/notification-channels", {name: "pd", kind: "pagerduty", secret: PD_KEY}, headers: admin, on: server)["id"].as_i64
    hook = ApiSpec.post("/api/v1/notification-channels", {name: "hook", kind: "webhook", url: "https://example.com/in/abc123tokenxyz", secret: WH_SECRET}, headers: admin, on: server)
    secret_free(hook, WH_SECRET, "abc123tokenxyz")

    [
      ApiSpec.get("/api/v1/notification-channels", headers: admin, on: server),
      ApiSpec.get("/api/v1/notification-channels/#{id}", headers: admin, on: server),
      ApiSpec.call("PUT", "/api/v1/notification-channels/#{id}", {name: "pd2", secret: "new-routing-key-9"}.to_json, headers: admin, on: server),
      ApiSpec.call("PUT", "/api/v1/notification-channels/#{hook["id"].as_i64}", {enabled: false}.to_json, headers: admin, on: server),
    ].each do |reply|
      reply.status.should eq(200), reply.body
      secret_free(reply, PD_KEY, WH_SECRET, "abc123tokenxyz", "new-routing-key-9")
    end

    listed = ApiSpec.get("/api/v1/notification-channels", headers: admin, on: server)["items"].as_a
    listed.map { |c| c["name"].as_s }.should eq(["pd2", "hook"])
    listed.each { |c| c.as_h.keys.should eq(%w[id name kind enabled min_severity email url_host has_secret]) }
    listed[0]["url_host"].as_s.should eq("events.pagerduty.com")
  end

  it "keeps a URL and key that an update does not mention, and replaces or clears the ones it does" do
    id = ApiSpec.post("/api/v1/notification-channels", {name: "hook", kind: "webhook", url: "https://example.com/in/one", secret: WH_SECRET}, headers: admin, on: server)["id"].as_i64

    ApiSpec.call("PUT", "/api/v1/notification-channels/#{id}", {min_severity: "critical"}.to_json, headers: admin, on: server).status.should eq(200)
    kept = built.channels.find(id).not_nil!
    {kept.url, kept.secret, kept.min_severity.to_s}.should eq({"https://example.com/in/one", WH_SECRET, "Critical"})

    ApiSpec.call("PUT", "/api/v1/notification-channels/#{id}", {url: "https://example.com/in/two", secret: "next"}.to_json, headers: admin, on: server).status.should eq(200)
    built.channels.find(id).not_nil!.url.should eq("https://example.com/in/two")
    built.channels.find(id).not_nil!.secret.should eq("next")

    cleared = ApiSpec.call("PUT", "/api/v1/notification-channels/#{id}", {secret: nil}.to_json, headers: admin, on: server)
    cleared["has_secret"].as_bool.should be_false
    built.channels.find(id).not_nil!.secret.should be_nil
  end

  it "refuses webhook URLs that are not https, carry credentials, or point inside the network" do
    real = AlertSpec::Notify::Egress.new(false, ->(host : String) { Notify::Egress.resolve(host) })
    strict = AlertSpec.build(real)
    refused = [
      "http://hooks.example.com/x", "ftp://hooks.example.com/x", "https://user:pw@hooks.example.com/x", "hooks.example.com/x",
      "https://127.0.0.1/hook", "https://localhost/hook", "https://[::1]/hook", "https://10.0.0.5/hook", "https://192.168.0.9/hook",
      "https://172.16.5.5/hook", "https://169.254.169.254/latest/meta-data/", "https://[::ffff:169.254.169.254]/x", "https://0.0.0.0/x",
    ]
    refused.each do |url|
      reply = ApiSpec.post("/api/v1/notification-channels", {name: "bad", kind: "webhook", url: url}, headers: admin, on: strict.server)
      reply.status.should eq(422)
      reply["error"]["code"].as_s.should eq("invalid_request")
      reply["error"]["message"].as_s.should start_with("url: ")
      reply.body.should_not contain("169.254")
    end
    strict.channels.all.should be_empty

    # a name that points inside the network (DNS rebinding) is refused too
    rebinding = AlertSpec.build(Notify::Egress.new(false, ->(_h : String) { [Socket::IPAddress.new("10.1.2.3", 0)] }))
    ApiSpec.post("/api/v1/notification-channels", {name: "bad", kind: "slack", url: "https://hooks.example.com/x"}, headers: admin, on: rebinding.server).status.should eq(422)

    # and so is a change of URL on a channel that exists
    strict.channels.create(Notify::Destination.new("s", Notify::Kind::Slack, url: SLACK_URL))
    ApiSpec.call("PUT", "/api/v1/notification-channels/1", {url: "https://10.0.0.1/x"}.to_json, headers: admin, on: strict.server).status.should eq(422)
    strict.channels.find(1_i64).not_nil!.url.should eq(SLACK_URL)
  end

  it "allows internal hosts and plain http when JOOBQUI_ALLOW_PRIVATE_WEBHOOKS is on" do
    lax = AlertSpec.build(Notify::Egress.new(true, ->(host : String) { Notify::Egress.resolve(host) }))
    ApiSpec.post("/api/v1/notification-channels", {name: "dev", kind: "webhook", url: "http://127.0.0.1:9000/hook"}, headers: admin, on: lax.server).status.should eq(201)
  end

  it "checks the other fields" do
    post_channel(server, {name: "a", kind: "carrier-pigeon"}).status.should eq(422)
    post_channel(server, {name: "", kind: "slack", url: SLACK_URL}).status.should eq(422)
    post_channel(server, {name: "x" * 81, kind: "slack", url: SLACK_URL}).status.should eq(422)
    post_channel(server, {name: "a", kind: "slack"}).status.should eq(422)     # no URL
    post_channel(server, {name: "a", kind: "pagerduty"}).status.should eq(422) # no integration key
    post_channel(server, {name: "a", kind: "email"}).status.should eq(422)     # no address
    post_channel(server, {name: "a", kind: "email", email: "not an address"}).status.should eq(422)
    post_channel(server, {name: "a", kind: "email", email: "a@b.co\r\nBcc: x@y.co"}).status.should eq(422)
    post_channel(server, {name: "a", kind: "slack", url: SLACK_URL, min_severity: "dire"}).status.should eq(422)
    post_channel(server, {name: "a", kind: "slack", url: SLACK_URL, enabled: "yes"}).status.should eq(422)
    post_channel(server, {name: "a", kind: "slack", url: SLACK_URL, email: "a@example.com"}).status.should eq(422)

    ok = post_channel(server, {name: "mail", kind: "email", email: "oncall@example.com"})
    ok.status.should eq(201)
    ok["email"].as_s.should eq("oncall@example.com")
    ok["url_host"].raw.should be_nil
    ok["has_secret"].as_bool.should be_false
    post_channel(server, {name: "MAIL", kind: "email", email: "x@example.com"}).status.should eq(409) # names are unique, whatever the case

    id = ok["id"].as_i64
    ApiSpec.call("PUT", "/api/v1/notification-channels/#{id}", {kind: "slack"}.to_json, headers: admin, on: server).status.should eq(422)
    ApiSpec.call("PUT", "/api/v1/notification-channels/#{id}", {email: "other@example.com"}.to_json, headers: admin, on: server)["email"].as_s.should eq("other@example.com")
  end

  it "refuses control characters in a channel's name" do
    ["a\nb", "a\r\nb", "a\u0000b"].each do |name|
      post_channel(server, {name: name, kind: "slack", url: SLACK_URL}).status.should eq(422)
    end
    id = post_channel(server, {name: "fine", kind: "slack", url: SLACK_URL})["id"].as_i64
    ApiSpec.call("PUT", "/api/v1/notification-channels/#{id}", {name: "x\ny"}.to_json, headers: admin, on: server).status.should eq(422)
  end

  it "reads and deletes a channel, and says when there is none" do
    id = ApiSpec.post("/api/v1/notification-channels", slack, headers: admin, on: server)["id"].as_i64
    ApiSpec.get("/api/v1/notification-channels/#{id}", headers: admin, on: server)["name"].as_s.should eq("ops-slack")
    ApiSpec.call("DELETE", "/api/v1/notification-channels/#{id}", headers: admin, on: server).status.should eq(204)
    ApiSpec.get("/api/v1/notification-channels/#{id}", headers: admin, on: server).status.should eq(404)
    ApiSpec.call("DELETE", "/api/v1/notification-channels/#{id}", headers: admin, on: server).status.should eq(404)
    ApiSpec.get("/api/v1/notification-channels/abc", headers: admin, on: server).status.should eq(404)
  end

  describe "test send" do
    receiver = AlertSpec::Receiver.new
    after_all { receiver.close }

    local = -> do
      AlertSpec.build(Notify::Egress.new(true, ->(host : String) { Notify::Egress.resolve(host) }))
    end

    before_each { receiver.hits.clear; receiver.statuses.clear }

    it "sends a sample alert and reports how it went" do
      lax = local.call
      id = ApiSpec.post("/api/v1/notification-channels", {name: "dev", kind: "slack", url: receiver.url}, headers: admin, on: lax.server)["id"].as_i64

      reply = ApiSpec.post("/api/v1/notification-channels/#{id}/test", headers: admin, on: lax.server)
      reply.status.should eq(200)
      reply["ok"].as_bool.should be_true
      reply["attempts"].as_i.should eq(1)
      reply["status"].as_i.should eq(200)
      reply["error"].raw.should be_nil
      JSON.parse(receiver.hits.first.body)["text"].as_s.should contain("Test notification")
    end

    it "reports a failure without the URL or the key, and does not retry" do
      lax = local.call
      id = ApiSpec.post("/api/v1/notification-channels", {name: "dev", kind: "webhook", url: receiver.url, secret: WH_SECRET}, headers: admin, on: lax.server)["id"].as_i64
      receiver.statuses = [500]

      reply = ApiSpec.post("/api/v1/notification-channels/#{id}/test", headers: admin, on: lax.server)
      reply.status.should eq(200)
      reply["ok"].as_bool.should be_false
      reply["attempts"].as_i.should eq(1)
      reply["status"].as_i.should eq(500)
      reply["error"].as_s.should contain("500")
      reply.body.should_not contain(WH_SECRET)
      reply.body.should_not contain("tokensecret123")
      reply.body.should_not contain("127.0.0.1")
    end

    it "sends a signed webhook test the receiver can verify" do
      lax = local.call
      id = ApiSpec.post("/api/v1/notification-channels", {name: "dev", kind: "webhook", url: receiver.url, secret: WH_SECRET}, headers: admin, on: lax.server)["id"].as_i64
      ApiSpec.post("/api/v1/notification-channels/#{id}/test", headers: admin, on: lax.server)["ok"].as_bool.should be_true

      hit = receiver.hits.first
      stamp = hit.headers["X-JoobQUI-Timestamp"]
      hit.headers["X-JoobQUI-Signature"].should eq("sha256=#{OpenSSL::HMAC.hexdigest(:sha256, WH_SECRET, "#{stamp}.#{hit.body}")}")
      JSON.parse(hit.body)["event"].as_s.should eq("test")
    end

    it "allows a test send to one channel once every few seconds" do
      lax = local.call
      id = ApiSpec.post("/api/v1/notification-channels", {name: "dev", kind: "slack", url: receiver.url}, headers: admin, on: lax.server)["id"].as_i64
      other = ApiSpec.post("/api/v1/notification-channels", {name: "dev2", kind: "slack", url: receiver.url}, headers: admin, on: lax.server)["id"].as_i64

      ApiSpec.post("/api/v1/notification-channels/#{id}/test", headers: admin, on: lax.server).status.should eq(200)
      again = ApiSpec.post("/api/v1/notification-channels/#{id}/test", headers: admin, on: lax.server)
      again.status.should eq(429)
      again.headers["Retry-After"].should eq("5")
      receiver.hits.size.should eq(1)
      ApiSpec.post("/api/v1/notification-channels/#{other}/test", headers: admin, on: lax.server).status.should eq(200)
    end

    it "reports a mail the server rejected as not sent" do
      refusing = AlertSpec.build(Notify::Egress.new(true, ->(host : String) { Notify::Egress.resolve(host) }), ->(_to : String, _subject : String, _html : String) { raise Notify::DeliveryFailed.new("SMTP server answered 550 where 250 was expected", retry: false) })
      id = ApiSpec.post("/api/v1/notification-channels", {name: "mail", kind: "email", email: "oncall@example.com"}, headers: admin, on: refusing.server)["id"].as_i64

      reply = ApiSpec.post("/api/v1/notification-channels/#{id}/test", headers: admin, on: refusing.server)
      reply.status.should eq(200)
      reply["ok"].as_bool.should be_false
      reply["error"].as_s.should contain("550")
    end

    it "tests an email channel through the mailer" do
      lax = local.call
      id = ApiSpec.post("/api/v1/notification-channels", {name: "mail", kind: "email", email: "oncall@example.com"}, headers: admin, on: lax.server)["id"].as_i64

      ApiSpec.post("/api/v1/notification-channels/#{id}/test", headers: admin, on: lax.server)["ok"].as_bool.should be_true
      lax.mails.map(&.first).should eq(["oncall@example.com"])
      lax.mails.first[1].should contain("Test notification")
    end

    it "refuses at send time a stored channel that points inside the network, without connecting" do
      real = AlertSpec.build(Notify::Egress.new(false, ->(host : String) { Notify::Egress.resolve(host) }))
      destination = real.channels.create(Notify::Destination.new("sneaky", Notify::Kind::Webhook, url: "https://127.0.0.1:#{receiver.port}/steal"))

      reply = ApiSpec.post("/api/v1/notification-channels/#{destination.id}/test", headers: admin, on: real.server)
      reply["ok"].as_bool.should be_false
      reply["error"].as_s.should contain("inside the network")
      receiver.hits.should be_empty
    end

    it "keeps secrets out of the logs while it does all this" do
      logs = Log::MemoryBackend.new
      Log.builder.bind("joobqui.*", Log::Severity::Debug, logs)
      begin
        lax = local.call
        id = ApiSpec.post("/api/v1/notification-channels", {name: "dev", kind: "pagerduty", url: receiver.url("/v2/xyz-token-777"), secret: PD_KEY}, headers: admin, on: lax.server)["id"].as_i64
        receiver.statuses = [500]
        ApiSpec.post("/api/v1/notification-channels/#{id}/test", headers: admin, on: lax.server)
        ApiSpec.call("PUT", "/api/v1/notification-channels/#{id}", {secret: "rotated-key-555"}.to_json, headers: admin, on: lax.server)
        ApiSpec.call("DELETE", "/api/v1/notification-channels/#{id}", headers: admin, on: lax.server)

        text = logs.entries.map { |e| "#{e.message} #{e.data} #{e.exception.try(&.message)}" }.join("\n")
        text.should_not be_empty
        [PD_KEY, "xyz-token-777", "rotated-key-555"].each { |secret| text.should_not contain(secret) }
      ensure
        logs.entries.clear
      end
    end
  end
end
