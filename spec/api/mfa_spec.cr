require "./route_support"

private alias Api = JoobQUI::Api
private alias Mfa = JoobQUI::Api::Mfa

# The account system as the second step sees it: a password, then an account with (or without) a second factor.
private class MfaCredentials < ApiSpec::Fake
  property needs_mfa = true
  property enrolling = false
  getter finished = [] of Int64
  getter enrolled = 0

  def begin_sign_in(user : String, password : String) : Api::SignedIn | Api::MfaNeeded | Nil
    return unless user.downcase.strip == "ada" && password == "lovelace"

    needs_mfa ? Api::MfaNeeded.new(1_i64, "ada@example.com") : Api::SignedIn.new("ada@example.com", Api::Role::Operator, enrolling)
  end

  def finish_mfa_sign_in(account_id : Int64) : Api::SignedIn?
    @finished << account_id
    Api::SignedIn.new("ada@example.com", Api::Role::Operator)
  end

  def password_matches?(account_id : Int64, password : String) : Bool
    password == "lovelace"
  end

  def mfa_enrolled(context : HTTP::Server::Context) : Nil
    @enrolled += 1
  end
end

private class Env
  getter store = Mfa::MemoryStore.new
  getter box = Api::Notifications::SecretBox.new("a key for the specs")
  getter credentials = MfaCredentials.new
  getter audit = Api::MemoryAuditLog.new
  getter ended = [] of Int64
  property now = Time.utc(2026, 10, 23, 12, 0, 0)
  property required = [] of Api::Role
  property enrolling = false
  getter service : Mfa::Service
  getter server : Api::Server

  def initialize
    @store.add(1_i64)
    @store.add(2_i64)
    @service = Mfa::Service.new(@store, @box, -> { ApiSpec.store.redis }, required: -> { @required }, end_sessions: ->(id : Int64) { @ended << id; true }, clock: -> { @now })
    authenticator = Api::Authenticators.new([
      Api::BearerTokens.new([Api::BearerTokens.hash(ApiSpec::TOKEN)]),
      Api::BearerTokens.parse("#{Api::BearerTokens.hash("env-admin")}:admin"),
      Api::SessionCookie.new(-> { ApiSpec.browser.user.try { |name| Api::Principal.new(name, cookie: true, role: ApiSpec.browser.role, account_id: 1_i64, enrolling: @enrolling) } }),
    ] of Api::Authenticator)
    @server = Api::Server.new(authenticator, {"joobqui" => "spec"}, @credentials, Api::StaticQueues.new({"default" => 1}), ApiSpec.store,
      sign_up: Api::SignUp::Open, audit: @audit, mfa: @service)
  end

  def browser(role : Api::Role = Api::Role::Operator) : Nil
    ApiSpec.browser.user = "ada@example.com"
    ApiSpec.browser.role = role
  end

  def call(method : String, path : String, body = nil, headers = {} of String => String) : ApiSpec::Reply
    ApiSpec.call(method, "/api/v1#{path}", body.try(&.to_json), headers: headers, on: @server)
  end

  def secret_of(setup : ApiSpec::Reply) : String
    setup["secret"].as_s
  end

  # The code an app holding `secret` would show right now (or `steps` steps from now).
  def code(secret : String, steps : Int32 = 0) : String
    Mfa::Totp.code(Mfa::Base32.decode(secret).not_nil!, Mfa::Totp.step(@now) + steps)
  end

  # Enrols account 1 and answers its secret and recovery codes.
  def enrol : {String, Array(String)}
    browser
    secret = secret_of(call("POST", "/mfa/setup"))
    reply = call("POST", "/mfa/enable", {code: code(secret)})
    reply.status.should eq(200)
    @now += 30.seconds # the step that proved the app is spent
    {secret, reply["recovery_codes"].as_a.map(&.as_s)}
  end

  def sign_in : ApiSpec::Reply
    ApiSpec.browser.user = nil # a browser that is not signed in yet
    call("POST", "/session", {user: "ada", password: "lovelace"}, {} of String => String)
  end

  def second_step(challenge : String, code : String) : ApiSpec::Reply
    call("POST", "/session/mfa", {challenge: challenge, code: code}, {} of String => String)
  end

  # A challenge made without a password sign-in (which is capped per account), for specs that need many.
  def raw_challenge : String
    @service.open_challenge(1_i64)
  end

  def challenge : String
    reply = sign_in
    reply.status.should eq(401)
    reply["error"]["details"]["challenge"].as_s
  end
end

describe "TOTP" do
  it "gives the RFC 6238 test values (SHA-1, 8 digits) and, with 6 digits, their last six" do
    secret = "12345678901234567890".to_slice
    {59_i64 => "94287082", 1111111109_i64 => "07081804", 1111111111_i64 => "14050471", 1234567890_i64 => "89005924",
     2000000000_i64 => "69279037", 20000000000_i64 => "65353130"}.each do |time, expected|
      Mfa::Totp.code(secret, time // 30, 8).should eq(expected)
      Mfa::Totp.code(secret, time // 30).should eq(expected[2..])
    end
  end

  it "speaks base32 the way RFC 4648 does, and reads it leniently" do
    Mfa::Base32.encode("foobar".to_slice).should eq("MZXW6YTBOI")
    Mfa::Base32.encode("f".to_slice).should eq("MY")
    Mfa::Base32.encode(Bytes.empty).should eq("")
    String.new(Mfa::Base32.decode("mzxw 6ytb-oi==").not_nil!).should eq("foobar")
    Mfa::Base32.decode("MZXW1").should be_nil # 1 is not in the alphabet
    secret = Mfa::Totp.generate_secret
    secret.size.should eq(32)
    Mfa::Base32.encode(Mfa::Base32.decode(secret).not_nil!).should eq(secret)
    Mfa::Totp.generate_secret.should_not eq(secret)
  end

  it "accepts a code a step early or late, and no more" do
    secret = Mfa::Totp.generate_secret
    key = Mfa::Base32.decode(secret).not_nil!
    now = Time.utc(2026, 10, 23, 12, 0, 10)
    step = Mfa::Totp.step(now)
    code = ->(offset : Int32) { Mfa::Totp.code(key, step + offset) }

    Mfa::Totp.match(secret, code.call(0), now).should eq(step)
    Mfa::Totp.match(secret, code.call(-1), now).should eq(step - 1)
    Mfa::Totp.match(secret, code.call(1), now).should eq(step + 1)
    Mfa::Totp.match(secret, code.call(-2), now).should be_nil
    Mfa::Totp.match(secret, code.call(2), now).should be_nil
    Mfa::Totp.match(secret, code.call(0).insert(3, " "), now).should eq(step) # apps show "123 456"
  end

  it "rejects what is not a six-digit code, and a secret that is not base32" do
    secret = Mfa::Totp.generate_secret
    ["", "12345", "1234567", "abcdef", "12 34 5", "١٢٣٤٥٦"].each { |text| Mfa::Totp.match(secret, text).should be_nil }
    Mfa::Totp.match("not base32!", "123456").should be_nil
  end

  it "describes the account to an app as an otpauth address" do
    uri = Mfa::Totp.uri("JoobQ Console", "ada+x@example.com", "ABCDEFGH")

    uri.should start_with("otpauth://totp/JoobQ%20Console:ada%2Bx%40example.com?")
    URI.parse(uri).query_params.to_h.should eq({"secret" => "ABCDEFGH", "issuer" => "JoobQ Console", "algorithm" => "SHA1", "digits" => "6", "period" => "30"})
  end
end

describe "two-factor authentication" do
  env = nil.as(Env?)
  current = -> { env.not_nil! }

  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    ApiSpec.reset
    env = Env.new
  end

  describe "enrolling" do
    it "gives a secret and an address once, keeps the secret sealed, and is described in the API description" do
      e = current.call
      e.browser
      reply = e.call("POST", "/mfa/setup")

      reply.status.should eq(200)
      secret = reply["secret"].as_s
      reply["uri"].as_s.should contain("secret=#{secret}")
      reply["uri"].as_s.should start_with("otpauth://totp/JoobQ%20Console:ada%40example.com?")

      sealed = e.store.state(1_i64).not_nil!.secret.not_nil!
      sealed.should_not contain(secret)
      e.box.open(sealed, "mfa:1").should eq(secret)
      expect_raises(Api::Notifications::SecretBox::Unreadable) { e.box.open(sealed, "mfa:2") } # bound to the account

      status = e.call("GET", "/mfa")
      status["enabled"].as_bool.should be_false
      status["pending_setup"].as_bool.should be_true
      status.body.should_not contain(secret)

      paths = e.call("GET", "/openapi.json").json["paths"]
      %w[/mfa /mfa/setup /mfa/enable /mfa/disable /mfa/recovery-codes /users/{id}/mfa/reset /session/mfa].each { |path| paths["/api/v1#{path}"]?.should_not be_nil }
      paths["/api/v1/mfa/enable"]["post"]["requestBody"]["content"]["application/json"]["schema"]["properties"].as_h.keys.should eq(["code"])
      paths["/api/v1/mfa/enable"]["post"]["responses"]["200"]["content"]["application/json"]["schema"]["$ref"].as_s.should end_with("RecoveryCodes")
    end

    it "is for a signed-in person, not for a token" do
      e = current.call
      token = ApiSpec::HEADER
      e.call("POST", "/mfa/setup", headers: token).json["error"]["code"].as_s.should eq("mfa_needs_session")
      e.call("GET", "/mfa", headers: token).status.should eq(403)
      e.call("POST", "/mfa/enable", {code: "123456"}, token).status.should eq(403)
      e.call("POST", "/mfa/setup", headers: {"Authorization" => "Bearer env-admin"}).status.should eq(403)
      e.call("POST", "/mfa/setup").status.should eq(401) # nobody signed in
    end

    it "turns on only with a right code, and hands out ten recovery codes that are kept as hashes" do
      e = current.call
      e.browser
      secret = e.secret_of(e.call("POST", "/mfa/setup"))

      wrong = e.call("POST", "/mfa/enable", {code: e.code(secret, 5)})
      wrong.status.should eq(401)
      wrong["error"]["code"].as_s.should eq("mfa_code_invalid")
      e.store.state(1_i64).not_nil!.enabled.should be_false

      right = e.call("POST", "/mfa/enable", {code: e.code(secret)})
      right.status.should eq(200)
      codes = right["recovery_codes"].as_a.map(&.as_s)
      codes.size.should eq(10)
      codes.uniq.size.should eq(10)
      codes.each { |code| code.should match(/\A[A-Z2-7]{4}(-[A-Z2-7]{4}){3}\z/) }
      e.store.state(1_i64).not_nil!.enabled.should be_true
      e.credentials.enrolled.should eq(1)

      kept = e.store.recovery_hashes(1_i64)
      kept.size.should eq(10)
      codes.each { |code| kept.should contain(Mfa::Service.hash_code(1_i64, code)) }
      kept.join.should_not contain(codes.first.delete('-'))
      e.call("GET", "/mfa").json.as_h.tap do |status|
        status["enabled"].as_bool.should be_true
        status["recovery_codes"].as_i.should eq(10)
        status["pending_setup"].as_bool.should be_false
      end
    end

    it "does not accept the code that proved the app as a sign-in code" do
      e = current.call
      e.browser
      secret = e.secret_of(e.call("POST", "/mfa/setup"))
      e.call("POST", "/mfa/enable", {code: e.code(secret)}).status.should eq(200)
      challenge = e.challenge

      replay = e.second_step(challenge, e.code(secret))

      replay.status.should eq(401)
      replay["error"]["code"].as_s.should eq("mfa_code_invalid")
      e.credentials.finished.should be_empty
    end

    it "refuses to start over while it is on, and to enable what was never set up" do
      e = current.call
      e.browser
      e.call("POST", "/mfa/enable", {code: "123456"}).status.should eq(422)
      e.enrol
      e.call("POST", "/mfa/setup").status.should eq(409)
      e.call("POST", "/mfa/enable", {code: "123456"}).status.should eq(422)
    end

    it "keeps the secret and the address out of the audit log, and records what was done" do
      e = current.call
      secret, codes = e.enrol

      actions = e.audit.events.map(&.action)
      actions.should contain("mfa.setup")
      actions.should contain("mfa.enable")
      everything = e.audit.events.to_json
      ([secret, "otpauth", "secret="] + codes + codes.map(&.delete('-'))).each { |text| everything.should_not contain(text) }
      e.audit.events.find!(&.action.==("mfa.enable")).detail.should eq("10 recovery codes issued")
    end
  end

  describe "signing in" do
    it "answers a right password with a challenge instead of a session, and nothing is signed in" do
      e = current.call
      e.enrol
      reply = e.sign_in

      reply.status.should eq(401)
      reply["error"]["code"].as_s.should eq("mfa_required")
      reply["error"]["details"]["expires_in"].as_i.should eq(300)
      challenge = reply["error"]["details"]["challenge"].as_s
      challenge.size.should be >= 40
      e.credentials.finished.should be_empty
      event = e.audit.events.select(&.action.==("session.sign_in")).last
      event.detail.should eq("password accepted; second factor required")
      event.actor.should eq("attempt:ada") # not signed in yet
      event.outcome.should eq("success")

      redis = ApiSpec.store.redis
      redis.get("#{Mfa::Service::PREFIX}#{challenge}").should be_nil # only the hash is kept
      key = "#{Mfa::Service::PREFIX}#{Digest::SHA256.hexdigest(challenge)}"
      redis.get(key).should eq("1")
      redis.ttl(key).should be <= 300
      redis.ttl(key).should be > 290
    end

    it "does not ask for a second factor when the password is wrong" do
      e = current.call
      e.enrol

      e.call("POST", "/session", {user: "ada", password: "nope"}, {} of String => String).json["error"]["code"].as_s.should eq("unauthenticated")
    end

    it "signs in with the challenge and a right code, and the challenge works once" do
      e = current.call
      secret, _ = e.enrol
      challenge = e.challenge

      done = e.second_step(challenge, e.code(secret))

      done.status.should eq(200)
      done["user"].as_s.should eq("ada@example.com")
      done["role"].as_s.should eq("operator")
      e.credentials.finished.should eq([1_i64])
      event = e.audit.events.select(&.action.==("session.mfa")).last
      event.actor.should eq("ada@example.com")
      event.detail.should eq("one-time code")
      event.outcome.should eq("success")

      again = e.second_step(challenge, e.code(secret, 1))
      again.status.should eq(401)
      again["error"]["code"].as_s.should eq("mfa_challenge_invalid")
      e.credentials.finished.size.should eq(1)
    end

    it "does not take a code twice: one used at this step is refused on a fresh challenge, the next step's is accepted" do
      e = current.call
      secret, _ = e.enrol
      code = e.code(secret)
      e.second_step(e.challenge, code).status.should eq(200)

      replay = e.second_step(e.challenge, code)
      replay.status.should eq(401)
      replay["error"]["code"].as_s.should eq("mfa_code_invalid")
      older = e.second_step(e.challenge, e.code(secret, -1)) # an earlier step than the one used is a replay too
      older.status.should eq(401)

      e.now += 30.seconds
      e.second_step(e.challenge, e.code(secret)).status.should eq(200)
      e.credentials.finished.size.should eq(2)
    end

    it "accepts a code from a clock that is a step off, but not two" do
      e = current.call
      secret, _ = e.enrol

      e.second_step(e.challenge, e.code(secret, 2)).status.should eq(401)
      e.second_step(e.challenge, e.code(secret, 1)).status.should eq(200)
    end

    it "lets one challenge only one right answer when two arrive together" do
      e = current.call
      secret, _ = e.enrol
      challenge = e.challenge
      code = e.code(secret)
      results = ::Channel(Int32).new(4)
      4.times { spawn { results.send(e.second_step(challenge, code).status) } }

      statuses = Array.new(4) { results.receive }.sort
      statuses.should eq([200, 401, 401, 401])
      e.credentials.finished.size.should eq(1)
    end

    it "burns a challenge after five wrong codes, even for the right one" do
      e = current.call
      secret, _ = e.enrol
      challenge = e.challenge

      5.times { e.second_step(challenge, "000000").json["error"]["code"].as_s.should eq("mfa_code_invalid") }

      late = e.second_step(challenge, e.code(secret))
      late.status.should eq(401)
      late["error"]["code"].as_s.should eq("mfa_challenge_invalid")
      ApiSpec.store.redis.exists("#{Mfa::Service::PREFIX}#{Digest::SHA256.hexdigest(challenge)}").should eq(0)
      e.credentials.finished.should be_empty
    end

    it "throttles an account across challenges, then says when to try again" do
      e = current.call
      secret, _ = e.enrol

      statuses = Array.new(11) { e.second_step(e.raw_challenge, "000000").status }

      statuses.first(10).uniq.should eq([401])
      statuses.last.should eq(429)
      limited = e.second_step(e.raw_challenge, e.code(secret))
      limited.status.should eq(429)
      limited.headers["Retry-After"].to_i.should be > 0
      e.credentials.finished.should be_empty
    end

    it "refuses a challenge nobody made, an empty one, and an oversized one, without learning which exist" do
      e = current.call
      e.enrol

      ["unknown", "x" * 500].each do |challenge|
        reply = e.second_step(challenge, "123456")
        reply.status.should eq(401)
        reply["error"]["code"].as_s.should eq("mfa_challenge_invalid")
      end
      e.call("POST", "/session/mfa", {challenge: "", code: "123456"}, {} of String => String).status.should eq(422)
      e.call("POST", "/session/mfa", {challenge: "x"}, {} of String => String).status.should eq(422)
    end

    it "throttles a client that tries many challenges" do
      e = current.call
      statuses = Array.new(31) { e.second_step("unknown", "123456").status }

      statuses.first(30).uniq.should eq([401])
      statuses.last.should eq(429)
    end

    it "lets a recovery code stand in for the app, once" do
      e = current.call
      _, codes = e.enrol

      first = e.second_step(e.challenge, codes[0].downcase.delete('-'))
      first.status.should eq(200)
      e.audit.events.select(&.action.==("session.mfa")).last.detail.should eq("recovery code used, 9 left")
      e.store.recovery_hashes(1_i64).size.should eq(9)

      again = e.second_step(e.challenge, codes[0])
      again.status.should eq(401)
      again["error"]["code"].as_s.should eq("mfa_code_invalid")
      e.second_step(e.challenge, codes[1]).status.should eq(200)
      e.browser
      e.call("GET", "/mfa").json["recovery_codes"].as_i.should eq(8)
      e.audit.events.to_json.should_not contain(codes[0].delete('-'))
    end

    it "lets a recovery code work only once when two requests use it together" do
      e = current.call
      _, codes = e.enrol
      challenges = [e.challenge, e.challenge, e.challenge]
      results = ::Channel(Int32).new(3)
      challenges.each { |challenge| spawn { results.send(e.second_step(challenge, codes[0]).status) } }

      Array.new(3) { results.receive }.sort.should eq([200, 401, 401])
    end

    it "does not give a session for a code of another account" do
      e = current.call
      e.enrol
      other = Mfa::Service.new(e.store, e.box, -> { ApiSpec.store.redis }, clock: -> { e.now })
      sealed = e.box.seal("JBSWY3DPEHPK3PXP", "mfa:2")
      e.store.start_setup(2_i64, sealed)
      e.store.enable(2_i64, sealed, 1_i64, [Mfa::Service.hash_code(2_i64, "AAAA-BBBB-CCCC-DDDD")])

      expect_raises(Mfa::WrongCode) { other.verify(1_i64, "AAAA-BBBB-CCCC-DDDD") }
      other.verify(2_i64, "AAAA-BBBB-CCCC-DDDD").how.should eq("recovery")
    end
  end

  describe "turning it off and replacing the recovery codes" do
    it "needs the password and a code, and clears the secret and the codes" do
      e = current.call
      secret, _ = e.enrol

      e.call("POST", "/mfa/disable", {code: e.code(secret), password: "wrong"}).status.should eq(401)
      e.call("POST", "/mfa/disable", {code: "000000", password: "lovelace"}).status.should eq(401)
      e.store.state(1_i64).not_nil!.enabled.should be_true

      done = e.call("POST", "/mfa/disable", {code: e.code(secret), password: "lovelace"})
      done.status.should eq(204)
      state = e.store.state(1_i64).not_nil!
      {state.enabled, state.secret, state.last_step}.should eq({false, nil, nil})
      e.store.recovery_hashes(1_i64).should be_empty
      intent, outcome = e.audit.events.select(&.action.==("mfa.disable")).last(2)
      {intent.outcome, outcome.outcome}.should eq({"pending", "success"})
    end

    it "limits password guesses on that route" do
      e = current.call
      secret, _ = e.enrol

      statuses = Array.new(6) { e.call("POST", "/mfa/disable", {code: e.code(secret), password: "wrong"}).status }

      statuses.first(5).uniq.should eq([401])
      statuses.last.should eq(429)
    end

    it "is refused for a role that must have it" do
      e = current.call
      secret, _ = e.enrol
      e.required = [Api::Role::Operator]

      refused = e.call("POST", "/mfa/disable", {code: e.code(secret), password: "lovelace"})
      refused.status.should eq(403)
      refused["error"]["code"].as_s.should eq("mfa_required_for_role")
      e.store.state(1_i64).not_nil!.enabled.should be_true
    end

    it "replaces the recovery codes on a right code, and the old ones stop working" do
      e = current.call
      secret, old = e.enrol

      e.call("POST", "/mfa/recovery-codes", {code: "000000"}).status.should eq(401)
      fresh = e.call("POST", "/mfa/recovery-codes", {code: e.code(secret)})
      fresh.status.should eq(200)
      codes = fresh["recovery_codes"].as_a.map(&.as_s)
      codes.size.should eq(10)
      (codes & old).should be_empty

      e.second_step(e.challenge, old[0]).status.should eq(401)
      e.second_step(e.challenge, codes[0]).status.should eq(200)
    end

    it "is refused when there is no second factor to ask about" do
      e = current.call
      e.browser
      e.call("POST", "/mfa/recovery-codes", {code: "123456"}).status.should eq(401)
      e.call("POST", "/mfa/disable", {code: "123456", password: "lovelace"}).status.should eq(401)
    end
  end

  describe "a role that must have it" do
    it "may do nothing but see who it is, sign out and enrol, until it has" do
      e = current.call
      e.browser(Api::Role::Admin)
      e.enrolling = true

      allowed = Api::Handler::ENROLMENT
      refused = [] of String
      ApiSpec.entries(e.server.router).each do |entry|
        label = "#{entry.method} #{entry.pattern}"
        next if allowed.includes?(label) || Api::Handler::PUBLIC.includes?(label)

        path = entry.pattern.gsub(/:\w+/, "x")
        reply = e.call(entry.method, path, entry.method == "GET" ? nil : {} of String => String)
        refused << label unless reply.status == 403 && reply["error"]["code"].as_s == "mfa_enrolment_required"
      end

      refused.should eq([] of String) # every other route says to enrol first
      e.call("GET", "/session")["mfa_enrolling"].as_bool.should be_true
      e.call("GET", "/mfa").status.should eq(200)
      e.call("POST", "/mfa/setup").status.should eq(200)
      e.call("GET", "/capabilities", headers: {} of String => String).status.should eq(200)
      e.call("DELETE", "/session").status.should eq(204)
    end

    it "cannot reach the live stream or the metrics" do
      e = current.call
      e.browser(Api::Role::Admin)
      e.enrolling = true

      stream = e.call("GET", "/stream", headers: ApiSpec::UPGRADE)
      stream.status.should eq(403)
      stream["error"]["code"].as_s.should eq("mfa_enrolment_required")
    end

    it "can do everything once enrolled" do
      e = current.call
      e.browser(Api::Role::Admin)
      e.enrolling = true
      secret = e.secret_of(e.call("POST", "/mfa/setup"))
      e.call("GET", "/queues").status.should eq(403)

      e.call("POST", "/mfa/enable", {code: e.code(secret)}).status.should eq(200)
      e.enrolling = false # the session is no longer limited (the real credentials clear it in the cookie)

      e.call("GET", "/queues").status.should eq(200)
    end

    it "is told at sign-in that it has to enrol" do
      e = current.call
      e.credentials.needs_mfa = false
      e.credentials.enrolling = true

      reply = e.sign_in
      reply.status.should eq(200)
      reply["mfa_enrolling"].as_bool.should be_true
      e.audit.events.select(&.action.==("session.sign_in")).last.detail.should eq("must set up two-factor authentication")
    end

    it "is the roles named in JOOBQUI_MFA_REQUIRED_ROLES, and a typo stops the start" do
      Mfa::Service.required_from_env("admin").should eq([Api::Role::Admin])
      Mfa::Service.required_from_env(" admin , Operator,admin ").should eq([Api::Role::Admin, Api::Role::Operator])
      Mfa::Service.required_from_env("").should eq([] of Api::Role)
      Mfa::Service.required_from_env(nil).should eq([] of Api::Role)
      expect_raises(ArgumentError, /JOOBQUI_MFA_REQUIRED_ROLES/) { Mfa::Service.required_from_env("admn") }
    end

    it "reports that it is required in the status" do
      e = current.call
      e.browser(Api::Role::Admin)
      e.required = [Api::Role::Admin]

      e.call("GET", "/mfa")["required"].as_bool.should be_true
    end
  end

  describe "an admin's reset" do
    it "removes the factor and its recovery codes, ends the account's sessions, and is recorded as critical" do
      e = current.call
      e.enrol
      e.browser(Api::Role::Admin)

      reply = e.call("POST", "/users/1/mfa/reset")

      reply.status.should eq(200)
      reply["reset"].as_bool.should be_true
      reply["sessions_ended"].as_bool.should be_true
      e.ended.should eq([1_i64])
      e.store.state(1_i64).not_nil!.enabled.should be_false
      e.store.recovery_hashes(1_i64).should be_empty
      rows = e.audit.events.select(&.action.==("mfa.reset"))
      rows.map(&.outcome).should eq(["pending", "success"]) # the intent first
      rows.last.target.should eq("account 1")
      rows.last.detail.should eq("factor removed, sessions ended")
    end

    it "is for admins, and not for a token from the environment unless that is allowed" do
      e = current.call
      e.enrol
      e.browser(Api::Role::Operator)
      e.call("POST", "/users/1/mfa/reset").status.should eq(403)
      e.store.state(1_i64).not_nil!.enabled.should be_true

      ApiSpec.browser.user = nil
      env_token = e.call("POST", "/users/1/mfa/reset", headers: {"Authorization" => "Bearer env-admin"})
      env_token.status.should eq(403)
      env_token["error"]["code"].as_s.should eq("env_token_admin")
    end

    it "is not found for an account that does not exist, and a bad id" do
      e = current.call
      e.browser(Api::Role::Admin)

      e.call("POST", "/users/99/mfa/reset").status.should eq(404)
      e.call("POST", "/users/abc/mfa/reset").status.should eq(404)
    end

    it "says so when the sessions could not be ended" do
      e = current.call
      e.enrol
      e.browser(Api::Role::Admin)
      service = Mfa::Service.new(e.store, e.box, -> { ApiSpec.store.redis }, end_sessions: ->(_id : Int64) { false })

      service.reset(1_i64).should eq({true, false})
    end
  end

  describe "secrets" do
    it "are in the answer that creates them and nowhere else: not in logs, status, errors, or the audit log" do
      backend = Log::MemoryBackend.new
      Log.setup("*", :debug, backend)
      e = current.call
      e.browser
      secret = e.secret_of(e.call("POST", "/mfa/setup"))
      code = e.code(secret)
      enabled = e.call("POST", "/mfa/enable", {code: code})
      codes = enabled["recovery_codes"].as_a.map(&.as_s)
      e.now += 30.seconds
      challenge = e.challenge
      wrong = e.second_step(challenge, "000000")
      status = e.call("GET", "/mfa")
      done = e.second_step(challenge, e.code(secret))
      e.call("POST", "/mfa/recovery-codes", {code: e.code(secret, 1)})

      forbidden = [secret, code, "otpauth", codes[0], codes[0].delete('-'), challenge]
      seen = [wrong.body, status.body, done.body, e.audit.events.to_json, backend.entries.map(&.message).join("\n"), backend.entries.map { |entry| entry.exception.try(&.message) }.join("\n")]
      forbidden.each do |text|
        seen.each { |where| where.should_not contain(text) }
      end
    ensure
      Log.setup("*", :info, Log::IOBackend.new)
    end
  end
end

describe "limits on the second factor" do
  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    ApiSpec.reset
  end

  it "opens only so many challenges for an account in five minutes, however the password is entered" do
    e = Env.new
    e.enrol
    statuses = Array.new(11) { e.sign_in.status }

    statuses.first(10).uniq.should eq([401])
    statuses.last.should eq(429)
    e.sign_in.headers["Retry-After"].to_i.should be > 0
  end

  it "refuses to enrol in production until JOOBQUI_SECRETS_KEY is set, and says why" do
    e = Env.new
    e.browser
    service = Mfa::Service.new(e.store, e.box, -> { ApiSpec.store.redis }, key_missing: -> { true })
    server = Api::Server.new(Api::SessionCookie.new(-> { Api::Principal.new("ada@example.com", cookie: true, account_id: 1_i64).as(Api::Principal?) }), {"joobqui" => "spec"}, e.credentials,
      Api::StaticQueues.new({"default" => 1}), ApiSpec.store, mfa: service)

    reply = ApiSpec.call("POST", "/api/v1/mfa/setup", headers: {} of String => String, on: server)
    reply.status.should eq(503)
    reply["error"]["code"].as_s.should eq("secrets_key_required")
    e.store.state(1_i64).not_nil!.secret.should be_nil # nothing was stored
  end

  it "knows production by CRYSTAL_ENV, and a key by it being set to something" do
    Mfa::Service.production_without_key?({"CRYSTAL_ENV" => "production"}).should be_true
    Mfa::Service.production_without_key?({"CRYSTAL_ENV" => "production", "JOOBQUI_SECRETS_KEY" => " "}).should be_true
    Mfa::Service.production_without_key?({"CRYSTAL_ENV" => "production", "JOOBQUI_SECRETS_KEY" => "k"}).should be_false
    Mfa::Service.production_without_key?({"CRYSTAL_ENV" => "development"}).should be_false
    Mfa::Service.production_without_key?({} of String => String).should be_false
  end
end

describe "tokens of an account that owes a second factor" do
  secret = "jq_" + "a" * 64
  request = -> { HTTP::Server::Context.new(HTTP::Request.new("GET", "/", HTTP::Headers{"Authorization" => "Bearer #{secret}"}), HTTP::Server::Response.new(IO::Memory.new)) }

  it "are no tokens until the owner has enrolled, and the refusal is noted once a minute, not once a request" do
    store = Api::MemoryTokenStore.new
    store.create("ci", Api::BearerTokens.hash(secret), Api::Role::Admin, "ada", 7_i64, nil)
    owes = true
    noted = [] of {String, String}
    authenticator = Api::StoredTokens.new(store, blocked: ->(id : Int64) { owes && id == 7_i64 }, refused: ->(token : Api::ApiToken, reason : String) { noted << {token.name, reason}; nil })

    3.times { authenticator.authenticate(request.call).should be_nil }
    noted.should eq([{"ci", "mfa_enrolment_required"}])

    owes = false
    principal = authenticator.authenticate(request.call).not_nil!
    principal.role.should eq(Api::Role::Admin)
    principal.alive?.should be_true

    owes = true # a socket opened with the token stops holding once its owner owes again
    principal.alive?.should be_false
  end

  it "work as before for a token that belongs to no account, or when nothing is required" do
    store = Api::MemoryTokenStore.new
    store.create("ci", Api::BearerTokens.hash(secret), Api::Role::Admin, "env", nil, nil)
    Api::StoredTokens.new(store, blocked: ->(_id : Int64) { true }).authenticate(request.call).should_not be_nil

    store2 = Api::MemoryTokenStore.new
    store2.create("ci", Api::BearerTokens.hash(secret), Api::Role::Admin, "ada", 7_i64, nil)
    Api::StoredTokens.new(store2).authenticate(request.call).should_not be_nil
  end

  it "cannot be told of for tokens from the environment, which say what roles they hold so the start can warn" do
    tokens = Api::BearerTokens.parse("#{Api::BearerTokens.hash("a")}:admin,#{Api::BearerTokens.hash("b")},#{Api::BearerTokens.hash("c")}:viewer")

    tokens.roles.should eq([Api::Role::Admin, Api::Role::Operator, Api::Role::Viewer])
    Api::BearerTokens.parse(nil).roles.should be_empty
  end
end
