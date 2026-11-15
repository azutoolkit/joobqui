require "./support"
require "../api/sso_support"

alias LockCP = ControlPlaneSpec::CP

private class LockFederation < LockCP::IdentityFederation
  def attach(org : UUID, idp : SsoSpec::Idp) : Nil
    config = JoobQUI::Api::Sso::Config.new(idp.issuer, SsoSpec::CLIENT_ID, SsoSpec::CLIENT_SECRET, "http://127.0.0.1:3000", allow_private: true, callback_path: "/auth/oidc/callback").validate!
    egress = JoobQUI::Api::Notifications::Egress.new(allow_private: true)
    @providers[org] = Provider.new(config, JoobQUI::Api::Sso::Provider.new(config, egress), egress)
  end
end

private PASSWORD = "Lock-spec-password9"
private JSON_H   = HTTP::Headers{"Content-Type" => "application/json", "X-Requested-With" => "joobqui"}

private def cookie(response : Azu::Testing::Response, name : String) : String
  response.headers.get?("Set-Cookie").try(&.compact_map { |line| line[/#{Regex.escape(name)}=([^;]+)/, 1]? }.first?) || ""
end

private def totp(secret : String) : String
  JoobQUI::Api::Mfa::Totp.code(JoobQUI::Api::Mfa::Base32.decode(secret).not_nil!, JoobQUI::Api::Mfa::Totp.step(Time.utc))
end

private def enable_mfa(db : DB::Database, mfa : LockCP::IdentityMfa, account : Int64) : String
  secret = JSON.parse(mfa.setup(account))["secret"].as_s
  mfa.enable(account, totp(secret))
  db.exec("UPDATE authly_factors SET last_step=NULL WHERE account_id=$1", account)
  secret
end

private def session_row(db : DB::Database, cookie : String)
  db.query_one("SELECT organization_id, environment_id FROM control_browser_sessions WHERE token_hash=$1", Digest::SHA256.hexdigest(cookie), as: {UUID?, UUID?})
end

private def browser(cookie : String, organization : UUID? = nil) : HTTP::Headers
  headers = JSON_H.dup
  headers["Cookie"] = "#{JoobQUI::SessionCookies::CONTROL_SESSION_COOKIE}=#{cookie}"
  headers["X-Organization-ID"] = organization.to_s if organization
  headers
end

# Account in org A (viewer) and B (admin); real services and endpoints, the SSO provider is the SSO specs' fake.
private def build(db : DB::Database)
  LockCP::Migrations.run(db)
  key = OpenSSL::PKey::RSA.new(2048)
  runtime = JoobQUI::Identity::Runtime.new(db, JoobQUI::Identity::Settings.new({
    "JOOBQUI_AUTH_MODE" => "dual", "JOOBQUI_AUTH_ISSUER" => "https://identity.example.test", "JOOBQUI_AUTH_KEY_ID" => "test",
    "JOOBQUI_AUTH_SIGNING_KEY" => key.to_pem, "JOOBQUI_AUTH_PUBLIC_KEYS" => {"test" => key.public_key.to_pem}.to_json,
  }))
  state = LockCP::PostgresControlState.new(db, ControlPlaneSpec.box)
  a, b = Array.new(2) { |i| state.organizations.create("lock-#{i}-#{UUID.random}", "Lock #{i}") }
  email = "#{UUID.random}@example.test"
  account = db.query_one("INSERT INTO accounts(email,username,password_hash) VALUES($1,'lock',$2) RETURNING id", email, Crypto::Bcrypt::Password.create(PASSWORD).to_s, as: Int64)
  {a => ControlPlaneSpec::T::Role::Viewer, b => ControlPlaneSpec::T::Role::Admin}.each { |org, role| state.organizations.grant(org.id, account, role) }
  environment = state.environments.create(a.id, "prod", "Production", "rediss://acl:secret@redis.example")
  limits, idp = ControlPlaneSpec::Limit.new, SsoSpec::Idp.new
  mfa = LockCP::IdentityMfa.new(db, limits, JoobQUI::Api::Notifications::SecretBox.new("test-mfa-key-only"))
  directory = LockCP::ConsoleDirectory.new(LockCP::PostgresOrganizationsReader.new(db))
  sessions = LockCP::PostgresBrowserSessions.new(db, runtime)
  login = LockCP::PasswordLogin.new(db, limits, directory, sessions, mfa)
  federation = LockFederation.new(db, runtime, limits, login, mfa, {} of String => String)
  federation.attach(a.id, idp)
  auth = LockCP::PostgresAuthenticator.new(db, runtime)
  app = Azu::App.new
  LockCP.register_console(app, directory, sessions)
  LockCP.register_identity(app, db, runtime, limits, mfa, login, federation)
  app.routes do
    endpoint LockCP::PasswordLoginEndpoint.new(login)
    endpoint LockCP::PasswordLoginMfaEndpoint.new(login, mfa)
  end
  http = Azu::Testing::Client.new(app, LockCP.api_handlers(LockCP::PostgresReadiness.new(db), "m" * 32, auth))
  {a: a, b: b, account: account, email: email, environment: environment, mfa: mfa, login: login, idp: idp, auth: auth, http: http}
end

if url = ENV["CONTROL_TEST_DATABASE_URL"]?
  describe "MFA step-up keeps the lock of the sign-in before it" do
    it "locks the session to the SSO organization when the account has MFA" do
      DB.open(url) do |db|
        w = build(db)
        begin
          db.exec("INSERT INTO authly_external_identities(id,account_id,issuer,subject) VALUES($1,$2,$3,'sub-ada')", UUID.random, w[:account], w[:idp].issuer)
          secret = enable_mfa(db, w[:mfa], w[:account])
          started = w[:http].get("/auth/oidc/start?organization_id=#{w[:a].id}")
          grant = w[:idp].authorize(started.headers["Location"], {"groups" => nil} of String => JSON::Any?)
          callback = w[:http].get("/auth/oidc/callback?code=#{grant[:code]}&state=#{grant[:state]}",
            headers: HTTP::Headers{"Cookie" => "#{JoobQUI::SessionCookies::OIDC_COOKIE}=#{cookie(started, JoobQUI::SessionCookies::OIDC_COOKIE)}"})
          callback.headers["Location"].should contain("mfa=required") # the provider vouched for org A, MFA is next
          challenge = HTTP::Headers{"Cookie" => "#{JoobQUI::SessionCookies::MFA_CHALLENGE_COOKIE}=#{cookie(callback, JoobQUI::SessionCookies::MFA_CHALLENGE_COOKIE)}", "X-Requested-With" => "joobqui", "Content-Type" => "application/json"}
          done = w[:http].post("/auth/login/mfa", headers: challenge, body: {challenge: "browser", code: totp(secret)}.to_json)
          token = cookie(done, JoobQUI::SessionCookies::CONTROL_SESSION_COOKIE)
          session_row(db, token)[0].should eq w[:a].id
          [401, 403].should contain(w[:http].get("/v1/console/session", headers: browser(token, w[:b].id)).status_code)
        ensure
          w[:idp].stop; w[:http].close
        end
      end
    end

    it "keeps the organization and environment lock when a locked session enables MFA" do
      DB.open(url) do |db|
        w = build(db)
        begin
          opened = w[:http].post("/v1/console/session", headers: ControlPlaneSpec.headers(w[:auth].issue(w[:a].id, w[:account], w[:environment].id)), body: "{}")
          locked = cookie(opened, JoobQUI::SessionCookies::CONTROL_SESSION_COOKIE)
          session_row(db, locked).should eq({w[:a].id, w[:environment].id}) # the token's own scope is the starting point
          secret = JSON.parse(w[:http].post("/auth/mfa/setup", headers: browser(locked), body: "{}").body)["secret"].as_s
          replaced = w[:http].post("/auth/mfa/enable", headers: browser(locked), body: {code: totp(secret)}.to_json)
          replaced.status_code.should eq 200
          session_row(db, cookie(replaced, JoobQUI::SessionCookies::CONTROL_SESSION_COOKIE)).should eq({w[:a].id, w[:environment].id})
        ensure
          w[:idp].stop; w[:http].close
        end
      end
    end

    it "leaves a password sign-in unlocked, with or without MFA" do
      DB.open(url) do |db|
        w = build(db)
        begin
          signed = w[:http].post("/auth/login", headers: JSON_H, body: {email: w[:email], password: PASSWORD, organization_id: w[:a].id.to_s}.to_json)
          token = cookie(signed, JoobQUI::SessionCookies::CONTROL_SESSION_COOKIE)
          session_row(db, token)[0].should be_nil
          chosen = w[:http].get("/v1/console/session", headers: browser(token, w[:b].id))
          chosen.status_code.should eq 200
          JSON.parse(chosen.body)["role"].as_s.should eq "admin"

          secret = enable_mfa(db, w[:mfa], w[:account])
          challenge = expect_raises(LockCP::ApiFailure) { w[:login].call(w[:email], PASSWORD, w[:a].id.to_s, "lock-spec") }.details.not_nil!["challenge"].as_s
          done = w[:http].post("/auth/login/mfa", headers: JSON_H, body: {challenge: challenge, code: totp(secret)}.to_json)
          done.status_code.should eq 200
          session_row(db, cookie(done, JoobQUI::SessionCookies::CONTROL_SESSION_COOKIE))[0].should be_nil
        ensure
          w[:idp].stop; w[:http].close
        end
      end
    end

    it "keeps the lock when the challenge is finished with a recovery code" do
      DB.open(url) do |db|
        w = build(db)
        begin
          secret = JSON.parse(w[:mfa].setup(w[:account]))["secret"].as_s
          codes = JSON.parse(w[:mfa].enable(w[:account], totp(secret)))["recovery_codes"].as_a.map(&.as_s)
          challenge = w[:mfa].challenge(w[:account], w[:a].id.to_s, locked: true)
          done = w[:http].post("/auth/login/mfa", headers: JSON_H, body: {challenge: challenge, code: codes.first}.to_json)
          done.status_code.should eq 200
          token = cookie(done, JoobQUI::SessionCookies::CONTROL_SESSION_COOKIE)
          session_row(db, token)[0].should eq w[:a].id
          [401, 403].should contain(w[:http].get("/v1/console/session", headers: browser(token, w[:b].id)).status_code)
        ensure
          w[:idp].stop; w[:http].close
        end
      end
    end

    it "takes a challenge stored without a lock flag as locked to its organization" do
      DB.open(url) do |db|
        w = build(db)
        begin
          secret = enable_mfa(db, w[:mfa], w[:account])
          token = Random::Secure.hex(32)
          payload = {purpose: "mfa", account_id: w[:account], organization_id: w[:a].id.to_s}.to_json # as stored before the flag existed
          db.exec("INSERT INTO authly_states(key_hash,payload,expires_at) VALUES($1,$2::jsonb,now()+interval '5 minutes')", Digest::SHA256.hexdigest(token), payload)
          done = w[:mfa].complete(token, totp(secret), "lock-spec")
          done.locked.should be_true
          done.organization.should eq w[:a].id.to_s
        ensure
          w[:idp].stop; w[:http].close
        end
      end
    end

    it "locks an SSO challenge without an organization to the account's first one" do
      DB.open(url) do |db|
        w = build(db)
        begin
          secret = enable_mfa(db, w[:mfa], w[:account])
          challenge = w[:mfa].challenge(w[:account], nil, locked: true)
          done = w[:mfa].complete(challenge, totp(secret), "lock-spec")
          done.organization.should be_nil
          done.locked.should be_true
          cookie, _ = w[:login].finish(done.account, done.organization, mfa_verified: true, locked: done.locked)
          first = db.query_one("SELECT organization_id FROM organization_memberships WHERE account_id=$1 ORDER BY organization_id LIMIT 1", w[:account], as: UUID)
          session_row(db, cookie)[0].should eq first
        ensure
          w[:idp].stop; w[:http].close
        end
      end
    end

    it "ends the token and the session it came from when MFA is enabled, and the replacement stays locked" do
      DB.open(url) do |db|
        w = build(db)
        begin
          api_token = w[:auth].issue(w[:a].id, w[:account], w[:environment].id)
          locked = cookie(w[:http].post("/v1/console/session", headers: ControlPlaneSpec.headers(api_token), body: "{}"), JoobQUI::SessionCookies::CONTROL_SESSION_COOKIE)
          secret = JSON.parse(w[:http].post("/auth/mfa/setup", headers: browser(locked), body: "{}").body)["secret"].as_s
          replaced = cookie(w[:http].post("/auth/mfa/enable", headers: browser(locked), body: {code: totp(secret)}.to_json), JoobQUI::SessionCookies::CONTROL_SESSION_COOKIE)
          db.query_one("SELECT revoked_at IS NOT NULL FROM control_tokens WHERE token_hash=$1", Digest::SHA256.hexdigest(api_token), as: Bool).should be_true
          w[:http].get("/v1/console/session", headers: browser(locked)).status_code.should eq 401
          w[:http].get("/v1/console/session", headers: browser(replaced)).status_code.should eq 200
          session_row(db, replaced).should eq({w[:a].id, w[:environment].id})
        ensure
          w[:idp].stop; w[:http].close
        end
      end
    end
  end
end
