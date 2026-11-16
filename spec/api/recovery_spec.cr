require "./support"

# Credentials that record what the recovery routes hand to the account system.
class RecoveryFake < ApiSpec::Fake
  getter reset_requests = [] of String
  getter resets = [] of {String, String}
  getter verified = [] of {String, String}
  getter resends = [] of String
  getter unverified = [] of String

  def request_password_reset(email : String) : Nil
    reset_requests << email
  end

  def reset_password(token : String, password : String) : Nil
    raise JoobQUI::Api::Invalid.new("This link is not valid or has expired. Ask for a new one.") unless token == "good-token"

    resets << {token, password}
  end

  def resend_verification(email : String) : Nil
    resends << email
  end

  def verify_email(token : String, password : String) : Nil
    raise JoobQUI::Api::Invalid.new("This link is not valid or has expired. Ask for a new one.") unless token == "good-token"
    raise JoobQUI::Api::Invalid.new("That is not the password this account was created with.") unless password == "Passw0rd!old1"

    verified << {token, password}
  end

  def sign_up_unverified(email : String, username : String, password : String, role : JoobQUI::Api::Role = JoobQUI::Api::Role::Viewer) : Nil
    unverified << email
  end
end

describe "password reset and email verification routes" do
  anonymous = {} of String => String
  fake = RecoveryFake.new
  server = nil.as(JoobQUI::Api::Server?)
  invite_server = nil.as(JoobQUI::Api::Server?)

  build = ->(policy : JoobQUI::Api::SignUp) do
    authenticator = JoobQUI::Api::Authenticators.new([
      JoobQUI::Api::BearerTokens.new([JoobQUI::Api::BearerTokens.hash(ApiSpec::TOKEN)]),
      JoobQUI::Api::SessionCookie.new(-> { ApiSpec.browser.user.try { |name| JoobQUI::Api::Principal.new(name, cookie: true, role: ApiSpec.browser.role) } }),
    ] of JoobQUI::Api::Authenticator)
    JoobQUI::Api::Server.new(authenticator, {"joobqui" => "spec"}, fake, JoobQUI::Api::StaticQueues.new({"default" => 1}), ApiSpec.store,
      sign_up: policy, verify_email: true)
  end

  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    ApiSpec.reset
    fake.reset_requests.clear
    fake.resets.clear
    fake.verified.clear
    fake.resends.clear
    fake.unverified.clear
    server ||= build.call(JoobQUI::Api::SignUp::Open)
    invite_server ||= build.call(JoobQUI::Api::SignUp::Invite)
  end

  forgot = ->(email : String, from : Hash(String, String)) do
    ApiSpec.post("/api/v1/password/forgot", {email: email}, headers: from, on: server.not_nil!)
  end

  it "answers 202 the same way for a known address, an unknown one and a malformed one, without signing in" do
    replies = ["ada@example.com", "nobody@example.com", "not an email", " ADA@example.com "].map { |email| forgot.call(email, anonymous) }

    replies.map(&.status).uniq.should eq([202])
    replies.map(&.body).uniq.size.should eq(1)
    replies.map { |reply| reply.headers.map { |name, _| name }.sort!.reject("X-Request-Id") }.uniq.size.should eq(1)
    replies.first["message"].as_s.should contain("If an account exists")
    fake.reset_requests.first.should eq("ada@example.com") # normalised before it reaches the account system
  end

  it "asks for an email" do
    reply = ApiSpec.post("/api/v1/password/forgot", {nothing: 1}, headers: anonymous, on: server.not_nil!)

    reply.status.should eq(422)
    fake.reset_requests.should be_empty
  end

  it "needs the CSRF header like every state-changing call" do
    reply = ApiSpec.post("/api/v1/password/forgot", {email: "ada@example.com"}, headers: anonymous, csrf: false, on: server.not_nil!)

    reply.status.should eq(403)
    fake.reset_requests.should be_empty
  end

  it "mails an address three times an hour and then goes on answering 202, so the limit shows nothing" do
    replies = Array.new(5) { forgot.call("ada@example.com", anonymous) }

    replies.map(&.status).uniq.should eq([202])
    replies.map(&.body).uniq.size.should eq(1)
    fake.reset_requests.size.should eq(3)
    forgot.call("other@example.com", anonymous) # another address is not held back
    fake.reset_requests.size.should eq(4)
  end

  it "slows a client down across all three routes, and says when to come back" do
    10.times { |i| forgot.call("user#{i}@example.com", anonymous).status.should eq(202) }

    reply = forgot.call("one-more@example.com", anonymous)
    reply.status.should eq(429)
    reply.headers["Retry-After"].to_i.should be > 0
    ApiSpec.post("/api/v1/password/reset", {token: "good-token", password: "Passw0rd!new1"}, headers: anonymous, on: server.not_nil!).status.should eq(429)
    ApiSpec.post("/api/v1/email/verify", {token: "good-token", password: "Passw0rd!old1"}, headers: anonymous, on: server.not_nil!).status.should eq(429)
  end

  it "resets with a good token, and refuses an unknown one in the usual error envelope" do
    bad = ApiSpec.post("/api/v1/password/reset", {token: "nope", password: "Passw0rd!new1"}, headers: anonymous, on: server.not_nil!)
    bad.status.should eq(422)
    bad["error"]["code"].as_s.should eq("invalid_request")
    fake.resets.should be_empty

    good = ApiSpec.post("/api/v1/password/reset", {token: "good-token", password: "Passw0rd!new1"}, headers: anonymous, on: server.not_nil!)
    good.status.should eq(204)
    fake.resets.should eq([{"good-token", "Passw0rd!new1"}])
    ApiSpec.post("/api/v1/password/reset", {password: "Passw0rd!new1"}, headers: anonymous, on: server.not_nil!).status.should eq(422) # no token
  end

  it "confirms an email with a good token" do
    ApiSpec.post("/api/v1/email/verify", {token: "nope", password: "Passw0rd!old1"}, headers: anonymous, on: server.not_nil!).status.should eq(422)
    ApiSpec.post("/api/v1/email/verify", {token: "good-token", password: "wrong"}, headers: anonymous, on: server.not_nil!).status.should eq(422) # not the sign-up password
    ApiSpec.post("/api/v1/email/verify", {token: "good-token"}, headers: anonymous, on: server.not_nil!).status.should eq(422)                    # no password
    fake.verified.should be_empty
    ApiSpec.post("/api/v1/email/verify", {token: "good-token", password: "Passw0rd!old1"}, headers: anonymous, on: server.not_nil!).status.should eq(204)
    fake.verified.should eq([{"good-token", "Passw0rd!old1"}])
  end

  it "resends a confirmation the same way for every address, three an hour per address" do
    send = ->(email : String) { ApiSpec.post("/api/v1/email/resend", {email: email}, headers: anonymous, on: server.not_nil!) }

    replies = [send.call("ada@example.com"), send.call("nobody@example.com"), send.call(" ADA@example.com ")]

    replies.map(&.status).uniq.should eq([202])
    replies.map(&.body).uniq.size.should eq(1)
    fake.resends.should eq(["ada@example.com", "nobody@example.com", "ada@example.com"])
    send.call("ada@example.com").status.should eq(202)
    send.call("ada@example.com").status.should eq(202) # over the quota: still 202, nothing sent
    fake.resends.count("ada@example.com").should eq(3)
  end

  it "also answers someone who is signed in, whatever their role" do
    ApiSpec.browser.user = "ada@example.com"
    ApiSpec.browser.role = JoobQUI::Api::Role::Viewer

    forgot.call("ada@example.com", anonymous).status.should eq(202)
    ApiSpec.post("/api/v1/email/verify", {token: "good-token", password: "Passw0rd!old1"}, headers: anonymous, on: server.not_nil!).status.should eq(204)
  end

  it "makes an account that must confirm its email, unless an invite vouched for it" do
    body = {email: "grace@example.com", username: "grace", password: "Passw0rd!grace"}

    open = ApiSpec.post("/api/v1/accounts", body, headers: anonymous, on: server.not_nil!)
    open.status.should eq(201)
    open["verification_required"].as_bool.should be_true
    fake.unverified.should eq(["grace@example.com"])

    code = JoobQUI::Api::Invites.new(ApiSpec.store.redis).create
    invited = ApiSpec.post("/api/v1/accounts", body.merge({email: "hopper@example.com", username: "hopper", invite: code}), headers: anonymous, on: invite_server.not_nil!)
    invited.status.should eq(201)
    invited["verification_required"].as_bool.should be_false
    fake.unverified.should eq(["grace@example.com"]) # the invited account went the ordinary way
    fake.signed_up.last.should start_with("hopper@example.com")
  end

  it "makes accounts the ordinary way when the policy is off" do
    plain = ApiSpec.build_server(JoobQUI::Api::SignUp::Open)

    reply = ApiSpec.post("/api/v1/accounts", {email: "plain@example.com", username: "plain", password: "Passw0rd!plain"}, headers: anonymous, on: plain)

    reply.status.should eq(201)
    reply["verification_required"].as_bool.should be_false
    fake.unverified.should be_empty
  end
end
