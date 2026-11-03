require "./runtime_spec"

module IdentitySpec
  def self.fixture(db)
    CP::Migrations.run(db)
    runtime = JoobQUI::Identity::Runtime.new(db, settings)
    state = CP::PostgresControlState.new(db, CP::SecretBox.new("test:#{KEY}"))
    account = db.query_one("INSERT INTO accounts(email,username,password_hash) VALUES($1,'identity-test',$2) RETURNING id", "#{UUID.random}@example.test", Crypto::Bcrypt::Password.create("identity-test-password").to_s, as: Int64)
    org = state.organizations.create("identity-#{UUID.random}", "Identity")
    state.organizations.grant(org.id, account, Tenancy::Role::Admin)
    mfa = CP::IdentityMfa.new(db, CP::PostgresRateLimits.new(db), JoobQUI::Api::Notifications::SecretBox.new("test-mfa-key-only"))
    login = CP::PasswordLogin.new(db, CP::PostgresRateLimits.new(db), CP::ConsoleDirectory.new(CP::PostgresOrganizationsReader.new(db), state.environments), CP::PostgresBrowserSessions.new(db, runtime), mfa)
    {runtime, state, account, org, mfa, login}
  end
end

if url = ENV["CONTROL_TEST_DATABASE_URL"]?
  describe "Authly host flows" do
    it "requires MFA, preserves challenge details, consumes recovery codes once and revokes pre-enrollment sessions" do
      DB.open(url) do |db|
        runtime, state, account, org, mfa, login = IdentitySpec.fixture(db)
        old, _ = login.finish(account, org.id.to_s)
        secret = JSON.parse(mfa.setup(account))["secret"].as_s
        code = JoobQUI::Api::Mfa::Totp.code(JoobQUI::Api::Mfa::Base32.decode(secret).not_nil!, JoobQUI::Api::Mfa::Totp.step(Time.utc))
        codes = JSON.parse(mfa.enable(account, code))["recovery_codes"].as_a.map(&.as_s)
        auth = CP::PostgresAuthenticator.new(db, runtime)
        auth.authenticate(old, org.id.to_s).should be_nil
        email = db.query_one("SELECT email FROM accounts WHERE id=$1", account, as: String)
        failure = expect_raises(CP::ApiFailure) { login.call(email, "identity-test-password", org.id.to_s, "test") }
        failure.code.should eq "mfa_required"
        challenge = failure.details.not_nil!["challenge"].as_s
        expect_raises(CP::ApiFailure) { mfa.complete(challenge, "000000", "test") }
        mfa.complete(challenge, codes.first, "test").should eq({account, org.id.to_s})
        expect_raises(CP::ApiFailure) { mfa.complete(challenge, codes[1], "test") }
        another = mfa.challenge(account, org.id.to_s)
        expect_raises(CP::ApiFailure) { mfa.complete(another, codes.first, "test") }
        browser, _ = login.finish(account, org.id.to_s, true)
        auth.authenticate(browser, org.id.to_s).not_nil!.mfa_verified.should be_true
        machine = CP::Principal.new(org.id, account, Tenancy::Role::Admin, kind: "machine", scopes: %w[console:read console:write])
        expect_raises(CP::ApiFailure) { machine.authorize!("POST", "/v1/console/session") }
        restricted = machine.copy_with(kind: "human", mfa_enrolling: true)
        expect_raises(CP::ApiFailure) { restricted.authorize!("GET", "/v1/environments") }
        restricted.authorize!("POST", "/auth/mfa/enable")
      end
    end

    it "atomically resets the password and revokes both generations and owned clients without disabling MFA" do
      DB.open(url) do |db|
        runtime, state, account, org, mfa, login = IdentitySpec.fixture(db)
        browser, _ = login.finish(account, org.id.to_s)
        client, secret = runtime.clients.create("reset-owner", org.id, account, nil, "console:read")
        access = JSON.parse(IdentitySpec.machine_token(runtime, client.id.to_s, secret, "console:read"))["access_token"].as_s
        row = db.query_one("SELECT email,password_hash FROM accounts WHERE id=$1", account, as: {String, String})
        token = Random::Secure.hex(32)
        db.exec("INSERT INTO authly_states(key_hash,payload,expires_at) VALUES($1,$2::jsonb,now()+interval '5 minutes')", Digest::SHA256.hexdigest(token), {purpose: "reset", account_id: account, email: row[0], fingerprint: Digest::SHA256.hexdigest(row[1])}.to_json)
        recovery = CP::IdentityRecovery.new(db, runtime, CP::PostgresRateLimits.new(db), {} of String => String)
        recovery.reset(token, "new-identity-password")
        CP::PostgresAuthenticator.new(db, runtime).authenticate(browser, org.id.to_s).should be_nil
        runtime.machine(access, "api").should be_nil
        expect_raises(CP::ApiFailure) { recovery.reset(token, "another-identity-password") }
        db.query_one("SELECT password_hash FROM accounts WHERE id=$1", account, as: String).try { |hash| Crypto::Bcrypt::Password.new(hash).verify("new-identity-password").should be_true }
      end
    end

    it "never derives tenant membership from email and preserves manually locked roles" do
      DB.open(url) do |db|
        runtime, state, account, org, mfa, login = IdentitySpec.fixture(db)
        other = state.organizations.create("identity-other-#{UUID.random}", "Other")
        federation = CP::IdentityFederation.new(db, runtime, CP::PostgresRateLimits.new(db), login, mfa, {} of String => String)
        email = db.query_one("SELECT email FROM accounts WHERE id=$1", account, as: String)
        external = JoobQUI::Api::Sso::Identity.new(UUID.random.to_s, email, "Test", ["viewers"])
        config = JoobQUI::Api::Sso::Config.new("https://idp.example", "id", "secret", runtime.settings.issuer, role_map: JoobQUI::Api::Sso::RoleMap.parse("viewers=viewer"), auto_create: false)
        expect_raises(CP::ApiFailure) { federation.resolve(org.id, config, external) }
        db.exec("INSERT INTO authly_external_identities(id,account_id,issuer,subject) VALUES($1,$2,$3,$4)", UUID.random, account, config.issuer, external.subject)
        federation.resolve(org.id, config, external).should eq account
        db.query_one("SELECT role FROM organization_memberships WHERE account_id=$1 AND organization_id=$2", account, org.id, as: String).should eq "admin"
        expect_raises(CP::ApiFailure) { federation.resolve(other.id, config, external) }
        db.query_one("SELECT count(*) FROM organization_memberships WHERE account_id=$1 AND organization_id=$2", account, other.id, as: Int64).should eq 0
      end
    end

    it "binds paid Authly codes to the deployment, S256 and browser, and bounds tokens by the paid period" do
      DB.open(url) do |db|
        runtime, state, account, org, mfa, login = IdentitySpec.fixture(db)
        browser, _ = login.finish(account, org.id.to_s)
        db.exec("INSERT INTO billing_accounts(organization_id,customer_id,state,paid_until,verified_at) VALUES($1,$2,'active',now()+interval '10 minutes',now())", org.id, UUID.random.to_s)
        ledger = JoobQUI::Licensing::Ledger.new(db, 2, runtime)
        actor = JoobQUI::Licensing::Actor.new(org.id, account, "admin")
        target, secret = ledger.register(actor, "https://paid.example")
        other, _ = ledger.register(actor, "https://other-paid.example")
        db.exec("UPDATE licensed_deployments SET auth_protocol='authly' WHERE organization_id=$1", org.id)
        verifier = Random::Secure.urlsafe_base64(48)
        challenge = Base64.urlsafe_encode(Digest::SHA256.digest(verifier), padding: false)
        nonce = Random::Secure.hex(32)
        authorization_url = ledger.authorize_oidc(actor, target.id, browser, challenge, Random::Secure.hex(32), target.callback, "selfhost:operate openid profile email", nonce)
        code = URI.parse(authorization_url).query_params["code"]
        code.count('.').should eq 2
        expect_raises(Authly::Error) { runtime.exchange_deployment_code(other.id.to_s, secret, code, verifier, other.callback) }
        expect_raises(Authly::Error) { runtime.exchange_deployment_code(target.id.to_s, secret, code, "wrong" * 10, target.callback) }
        reply = JSON.parse(runtime.exchange_deployment_code(target.id.to_s, secret, code, verifier, target.callback))
        Authly.jwt_decode(reply["id_token"].as_s)[0]["nonce"].as_s.should eq nonce
        access = reply["access_token"].as_s
        claims = runtime.verify(access, "deployments/#{target.id}").not_nil!
        claims["exp"].as_i64.should be <= (Time.utc + 10.minutes).to_unix
        runtime.verify(access, "api").should be_nil
        JSON.parse(runtime.introspect_token(target.id.to_s, access))["active"].as_bool.should be_true
        original_roles = ENV["JOOBQUI_MFA_REQUIRED_ROLES"]?
        begin
          ENV["JOOBQUI_MFA_REQUIRED_ROLES"] = "admin"
          JSON.parse(runtime.introspect_token(target.id.to_s, access))["active"].as_bool.should be_false
        ensure
          if original_roles
            ENV["JOOBQUI_MFA_REQUIRED_ROLES"] = original_roles
          else
            ENV.delete("JOOBQUI_MFA_REQUIRED_ROLES")
          end
        end
        expect_raises(Authly::Error) { runtime.exchange_deployment_code(target.id.to_s, secret, code, verifier, target.callback) }
        CP::PostgresBrowserSessions.new(db, runtime).revoke(browser, CP::Principal.new(org.id, account, Tenancy::Role::Admin))
        JSON.parse(runtime.introspect_token(target.id.to_s, access))["active"].as_bool.should be_false
      end
    end

    it "rejects delegated replay across independent verifier instances and exact-target tampering" do
      DB.open(url) do |db|
        runtime, state, account, org, mfa, login = IdentitySpec.fixture(db)
        # The production replay table is in the agent profile, not the SaaS profile.
        db.exec("CREATE TABLE IF NOT EXISTS authly_request_replays(key_hash text PRIMARY KEY,expires_at timestamptz NOT NULL)")
        env = UUID.random
        issuer = JoobQUI::Operations::AuthlyGrants.new(db, runtime.settings, runtime)
        verifier = JoobQUI::Operations::AuthlyGrants.new(db, runtime.settings)
        claims = JoobQUI::Operations::Claims.new(org.id, env, "account:#{account}", "admin", true, "POST", "/api/v1/queues/a/pause?x=1", "{}")
        token = issuer.sign(claims)
        expect_raises(JoobQUI::Operations::InvalidGrant) { verifier.verify(token, org.id, env, "POST", "/api/v1/queues/a/pause?x=2", "{}") }
        verifier.verify(token, org.id, env, "POST", claims.target, "{}").browser.should be_true
        expect_raises(JoobQUI::Operations::InvalidGrant) { issuer.verify(token, org.id, env, "POST", claims.target, "{}") }
        expect_raises(JoobQUI::Operations::InvalidGrant) { JoobQUI::Operations::AuthlyGrants.new(db, runtime.settings).verify(token, org.id, env, "POST", claims.target, "{}") }
      end
    end
  end
end
