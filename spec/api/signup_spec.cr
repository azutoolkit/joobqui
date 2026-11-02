require "./support"

describe JoobQUI::Api::SignUp do
  it "reads JOOBQUI_SIGNUP, and a value it does not know keeps the door shut" do
    JoobQUI::Api::SignUp.from_env(nil).should eq(JoobQUI::Api::SignUp::Closed)
    JoobQUI::Api::SignUp.from_env("").should eq(JoobQUI::Api::SignUp::Closed)
    JoobQUI::Api::SignUp.from_env(" Open ").should eq(JoobQUI::Api::SignUp::Open)
    JoobQUI::Api::SignUp.from_env("INVITE").should eq(JoobQUI::Api::SignUp::Invite)
    JoobQUI::Api::SignUp.from_env("closed").should eq(JoobQUI::Api::SignUp::Closed)
    JoobQUI::Api::SignUp.from_env("opne").should eq(JoobQUI::Api::SignUp::Closed)
  end
end

describe JoobQUI::Api::Invites do
  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    ApiSpec.reset
  end

  invites = -> { JoobQUI::Api::Invites.new(ApiSpec.store.redis) }
  key = ->(code : String) { JoobQUI::Api::Invites::PREFIX + Digest::SHA256.hexdigest(code) }

  it "keeps only a hash of the code, and lets it expire" do
    code = invites.call.create(1.second)

    ApiSpec.store.redis.exists(JoobQUI::Api::Invites::PREFIX + code).should eq(0)
    ttl = ApiSpec.store.redis.pttl(key.call(code)).as(Int64)
    ttl.should be > 0
    ttl.should be <= 1000
  end

  it "gives a code back with the time it had left, not a fresh week" do
    code = invites.call.create(2.hours)

    claim = invites.call.claim(code).not_nil!
    left = claim.left
    left.should be <= 2.hours
    left.should be > 119.minutes
    invites.call.claim(code).should be_nil

    invites.call.restore(code, claim)
    ApiSpec.store.redis.pttl(key.call(code)).as(Int64).should be_close(left.total_milliseconds, 5_000)
  end

  it "gives exactly one of many simultaneous claims the code" do
    code = invites.call.create
    answers = Channel(Bool).new

    10.times { spawn { answers.send(!invites.call.claim(code).nil?) } }
    winners = 0
    10.times { winners += 1 if answers.receive }

    winners.should eq(1)
  end
end

describe "sign-up policy" do
  anonymous = {} of String => String
  account = {email: "grace@example.com", username: "grace", password: "Passw0rd!grace"}
  closed_server = nil.as(JoobQUI::Api::Server?)
  invite_server = nil.as(JoobQUI::Api::Server?)

  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    ApiSpec.reset
    closed_server ||= ApiSpec.build_server(JoobQUI::Api::SignUp::Closed)
    invite_server ||= ApiSpec.build_server(JoobQUI::Api::SignUp::Invite)
  end

  it "tells the console which policy applies, without signing in" do
    {ApiSpec.server => "open", closed_server.not_nil! => "closed", invite_server.not_nil! => "invite"}.each do |server, policy|
      ApiSpec.get("/api/v1/capabilities", headers: anonymous, on: server)["sign_up"].as_s.should eq(policy)
    end
  end

  it "refuses every sign-up when closed, and never reaches the account system" do
    before = ApiSpec.credentials.signed_up.size
    reply = ApiSpec.post("/api/v1/accounts", account, headers: anonymous, on: closed_server.not_nil!)

    reply.status.should eq(403)
    reply["error"]["code"].as_s.should eq("sign_up_closed")
    ApiSpec.credentials.signed_up.size.should eq(before)
  end

  it "asks for an invite code when sign-up is by invitation" do
    missing = ApiSpec.post("/api/v1/accounts", account, headers: anonymous, on: invite_server.not_nil!)
    missing.status.should eq(403)
    missing["error"]["code"].as_s.should eq("invite_required")

    wrong = ApiSpec.post("/api/v1/accounts", account.merge({invite: "not-a-code"}), headers: anonymous, on: invite_server.not_nil!)
    wrong.status.should eq(403)
    wrong["error"]["code"].as_s.should eq("invite_required")
  end

  it "lets a valid invite code sign up once" do
    code = JoobQUI::Api::Invites.new(ApiSpec.store.redis).create

    first = ApiSpec.post("/api/v1/accounts", account.merge({invite: " #{code} "}), headers: anonymous, on: invite_server.not_nil!)
    first.status.should eq(201)
    first["user"].as_s.should eq("grace@example.com")

    again = ApiSpec.post("/api/v1/accounts", account.merge({email: "hopper@example.com", username: "hopper", invite: code}), headers: anonymous, on: invite_server.not_nil!)
    again.status.should eq(403)
  end

  it "keeps the invite when the sign-up it was used for is refused" do
    code = JoobQUI::Api::Invites.new(ApiSpec.store.redis).create

    refused = ApiSpec.post("/api/v1/accounts", {email: "ada@example.com", username: "ada", password: "Passw0rd!ada", invite: code}, headers: anonymous, on: invite_server.not_nil!)
    refused.status.should eq(422) # the email is taken

    retry = ApiSpec.post("/api/v1/accounts", account.merge({invite: code}), headers: anonymous, on: invite_server.not_nil!)
    retry.status.should eq(201)
  end

  it "does not use an invite up on a request that is missing a field" do
    code = JoobQUI::Api::Invites.new(ApiSpec.store.redis).create

    ApiSpec.post("/api/v1/accounts", {email: "a@example.com", username: "abc", invite: code}, headers: anonymous, on: invite_server.not_nil!).status.should eq(422)

    JoobQUI::Api::Invites.new(ApiSpec.store.redis).claim(code).should_not be_nil
  end

  it "counts wrong invite codes against the client, so a code cannot be guessed" do
    router = ApiSpec::SpecRouter.new
    throttle = JoobQUI::Api::LoginThrottle.new(limit: 2, window: 1.minute)
    invites = JoobQUI::Api::Invites.new(ApiSpec.store.redis)
    JoobQUI::Api::Resources::Accounts.new(ApiSpec.credentials, JoobQUI::Api::SignUp::Invite, invites, throttle).routes(router.azu)
    action, params = router.match("POST", "/accounts")
    guess = -> do
      body = account.merge({invite: "guess"}).to_json
      context = HTTP::Server::Context.new(HTTP::Request.new("POST", "/accounts", HTTP::Headers.new, body), HTTP::Server::Response.new(IO::Memory.new))
      action.call(JoobQUI::Api::Request.new(context, params))
    end

    2.times { expect_raises(JoobQUI::Api::Forbidden, /invite code/) { guess.call } }

    expect_raises(JoobQUI::Api::TooManyRequests) { guess.call }
  end
end
