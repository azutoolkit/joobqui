require "./support"

describe JoobQUI::Api::Resources::Accounts do
  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    ApiSpec.reset
  end

  anonymous = {} of String => String

  it "creates an account for someone who is not signed in, and reports the email it signs in as" do
    reply = ApiSpec.post("/api/v1/accounts", {email: "  Grace@Example.com ", username: "grace", password: "Passw0rd!grace"}, headers: anonymous)

    reply.status.should eq(201)
    reply["user"].as_s.should eq("grace@example.com")
    ApiSpec.credentials.signed_up.should contain("  Grace@Example.com |grace|Passw0rd!grace")
  end

  it "needs the CSRF header like every state change" do
    reply = ApiSpec.post("/api/v1/accounts", {email: "a@example.com", username: "abc", password: "Passw0rd!abc"}, headers: anonymous, csrf: false)

    reply.status.should eq(403)
    reply["error"]["code"].as_s.should eq("csrf")
  end

  it "says why an account was refused" do
    taken = ApiSpec.post("/api/v1/accounts", {email: "ada@example.com", username: "ada", password: "Passw0rd!ada"}, headers: anonymous)
    taken.status.should eq(422)
    taken["error"]["message"].as_s.should contain("already registered")

    missing = ApiSpec.post("/api/v1/accounts", {email: "b@example.com", username: "bob"}, headers: anonymous)
    missing.status.should eq(422)
    missing["error"]["message"].as_s.should eq("password is required")
  end

  it "slows a client that keeps trying: every attempt counts, whatever the answer" do
    router = ApiSpec::SpecRouter.new
    throttle = JoobQUI::Api::LoginThrottle.new(limit: 2, window: 1.minute)
    JoobQUI::Api::Resources::Accounts.new(ApiSpec.credentials, JoobQUI::Api::SignUp::Open, throttle: throttle).routes(router.azu)
    action, params = router.match("POST", "/accounts")
    attempt = -> do
      body = {email: "ada@example.com", username: "ada", password: "Passw0rd!ada"}.to_json
      context = HTTP::Server::Context.new(HTTP::Request.new("POST", "/accounts", HTTP::Headers.new, body), HTTP::Server::Response.new(IO::Memory.new))
      action.call(JoobQUI::Api::Request.new(context, params))
    end

    2.times { expect_raises(JoobQUI::Api::Invalid) { attempt.call } }

    expect_raises(JoobQUI::Api::TooManyRequests) { attempt.call }
  end

  it "is closed where the credentials offer no sign-up" do
    router = ApiSpec::SpecRouter.new
    JoobQUI::Api::Resources::Accounts.new(JoobQUI::Api::NoCredentials.new, JoobQUI::Api::SignUp::Open).routes(router.azu)
    action, params = router.match("POST", "/accounts")
    body = {email: "a@example.com", username: "abc", password: "Passw0rd!abc"}.to_json
    context = HTTP::Server::Context.new(HTTP::Request.new("POST", "/accounts", HTTP::Headers.new, body), HTTP::Server::Response.new(IO::Memory.new))

    error = expect_raises(JoobQUI::Api::Forbidden) { action.call(JoobQUI::Api::Request.new(context, params)) }

    error.code.should eq("sign_up_disabled")
  end

  it "tells clients apart by the header a trusted proxy sets, and by the socket otherwise" do
    context = ->(headers : Hash(String, String)) do
      request = HTTP::Request.new("POST", "/accounts", HTTP::Headers.new)
      headers.each { |name, value| request.headers[name] = value }
      HTTP::Server::Context.new(request, HTTP::Server::Response.new(IO::Memory.new))
    end
    behind_proxy = {"Fly-Client-IP" => "203.0.113.9, 10.0.0.1"}
    saved = JoobQUI::Api::Request.client_ip_header

    begin
      JoobQUI::Api::Request.client_ip_header = nil
      JoobQUI::Api::Request.new(context.call(behind_proxy), {} of String => String).client.should eq("unknown") # a client's own header means nothing

      JoobQUI::Api::Request.client_ip_header = "Fly-Client-IP"
      JoobQUI::Api::Request.new(context.call(behind_proxy), {} of String => String).client.should eq("unknown") # one address is expected, not a list
      JoobQUI::Api::Request.new(context.call({"Fly-Client-IP" => "203.0.113.9"}), {} of String => String).client.should eq("203.0.113.9")
      JoobQUI::Api::Request.client_ip_header = "X-Forwarded-For"
      JoobQUI::Api::Request.new(context.call({"X-Forwarded-For" => "1.2.3.4, 203.0.113.9"}), {} of String => String).client.should eq("203.0.113.9") # the proxy's entry, not the caller's
      JoobQUI::Api::Request.client_ip_header = "Fly-Client-IP"
      JoobQUI::Api::Request.new(context.call({} of String => String), {} of String => String).client.should eq("unknown")
      JoobQUI::Api::Request.new(context.call({"Fly-Client-IP" => "2001:db8::7"}), {} of String => String).client.should eq("2001:db8::7")
      JoobQUI::Api::Request.new(context.call({"Fly-Client-IP" => "not an address"}), {} of String => String).client.should eq("unknown") # forged keys are ignored
      JoobQUI::Api::Request.new(context.call({"Fly-Client-IP" => "#{"x" * 300}"}), {} of String => String).client.should eq("unknown")
    ensure
      JoobQUI::Api::Request.client_ip_header = saved
    end
  end
end
