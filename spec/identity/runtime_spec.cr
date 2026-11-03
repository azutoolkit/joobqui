require "../control_plane/foundation_spec"

module IdentitySpec
  def self.settings : JoobQUI::Identity::Settings
    key = OpenSSL::PKey::RSA.new(2048)
    JoobQUI::Identity::Settings.new({
      "JOOBQUI_AUTH_MODE"        => "dual",
      "JOOBQUI_AUTH_ISSUER"      => "https://identity.example.test",
      "JOOBQUI_AUTH_KEY_ID"      => "test",
      "JOOBQUI_AUTH_SIGNING_KEY" => key.to_pem,
      "JOOBQUI_AUTH_PUBLIC_KEYS" => {"test" => key.public_key.to_pem}.to_json,
    })
  end

  def self.machine_token(runtime : JoobQUI::Identity::Runtime, id : String, secret : String, scope : String) : String
    scope = scope.split.uniq.sort.join(' ')
    options = Authly.config.issuance_options.not_nil!.call(id, "client_credentials")
    token = Authly.access_token("client_credentials", client_id: id, client_secret: secret, scope: scope, options: options)
    runtime.store.store(token.jti, Authly.jwt_decode(token.access_token)[0].as_h)
    token.to_json
  end
end

if url = ENV["CONTROL_TEST_DATABASE_URL"]?
  describe "Authly PostgreSQL identity adapters" do
    it "atomically consumes codes and states across two store instances" do
      DB.open(url + "?max_pool_size=8") do |db|
        CP::Migrations.run(db)
        stores = Array.new(2) { JoobQUI::Identity::TokenStore.new(db) }
        id = UUID.random.to_s
        results = Channel(Bool).new(8)
        8.times { |i| spawn { results.send(stores[i % 2].consume(id, 60.seconds)) } }
        Array.new(8) { results.receive }.count(true).should eq 1
        states = Array.new(2) { JoobQUI::Identity::StateStore.new(db) }
        states.first.store(id)
        8.times { |i| spawn { results.send(states[i % 2].consume(id)) } }
        Array.new(8) { results.receive }.count(true).should eq 1
        stores.first.revoked?("unknown").should be_true
      end
    end

    it "bounds browser JWTs by the parent session and respects logout and account revocation" do
      DB.open(url) do |db|
        CP::Migrations.run(db)
        runtime = JoobQUI::Identity::Runtime.new(db, IdentitySpec.settings)
        state = CP::PostgresControlState.new(db, CP::SecretBox.new("test:#{KEY}"))
        account = db.query_one("INSERT INTO accounts(email,username,password_hash) VALUES($1,'authly','unused') RETURNING id", "#{UUID.random}@example.test", as: Int64)
        org = state.organizations.create("authly-#{UUID.random}", "Authly")
        state.organizations.grant(org.id, account, Tenancy::Role::Admin)
        principal = CP::Principal.new(org.id, account, Tenancy::Role::Admin, organization_locked: false)
        source = CP::PostgresSessions.new(db).issue(account)
        sessions = CP::PostgresBrowserSessions.new(db, runtime)
        browser = sessions.issue(principal, source)
        auth = CP::PostgresAuthenticator.new(db, runtime)
        auth.authenticate(browser, org.id.to_s).should_not be_nil
        claims = runtime.verify(browser, "api").not_nil!
        claims.subject.should eq "account:#{account}"
        runtime.verify(browser, "metrics").should be_nil
        db.exec("UPDATE organization_memberships SET role='viewer' WHERE organization_id=$1 AND account_id=$2", org.id, account)
        auth.authenticate(browser, org.id.to_s).not_nil!.role.should eq Tenancy::Role::Viewer
        sessions.revoke(browser, principal)
        auth.authenticate(browser, org.id.to_s).should be_nil
        source_browser = sessions.issue(principal, source)
        db.exec("UPDATE control_sessions SET revoked_at=now() WHERE account_id=$1", account)
        auth.authenticate(source_browser, org.id.to_s).should be_nil
      end
    end

    it "isolates machine credentials, scopes, current membership and rotation" do
      DB.open(url) do |db|
        CP::Migrations.run(db)
        runtime = JoobQUI::Identity::Runtime.new(db, IdentitySpec.settings)
        state = CP::PostgresControlState.new(db, CP::SecretBox.new("test:#{KEY}"))
        account = db.query_one("INSERT INTO accounts(email,username,password_hash) VALUES($1,'machine-owner','unused') RETURNING id", "#{UUID.random}@example.test", as: Int64)
        org = state.organizations.create("machine-#{UUID.random}", "Machine")
        state.organizations.grant(org.id, account, Tenancy::Role::Operator)
        client, secret = runtime.clients.create("automation", org.id, account, nil, "console:read")
        reply = JSON.parse(IdentitySpec.machine_token(runtime, client.id.to_s, secret, "console:read"))
        token = reply["access_token"].as_s
        reply["refresh_token"]?.should be_nil
        reply["expires_in"].as_i64.should eq 300
        principal = CP::PostgresAuthenticator.new(db, runtime).authenticate(token, org.id.to_s).not_nil!
        principal.kind.should eq "machine"
        principal.role.should eq Tenancy::Role::Operator
        CP::PostgresAuthenticator.new(db, runtime).authenticate(token, UUID.random.to_s).should be_nil
        expect_raises(Authly::Error) { IdentitySpec.machine_token(runtime, client.id.to_s, secret, "console:write") }
        runtime.clients.rotate(client.id, org.id)
        runtime.machine(token, "api").should be_nil
        metrics, metrics_secret = runtime.clients.create("metrics", nil, nil, nil, "metrics:read")
        metrics_token = JSON.parse(IdentitySpec.machine_token(runtime, metrics.id.to_s, metrics_secret, "metrics:read"))["access_token"].as_s
        runtime.machine(metrics_token, "metrics").should_not be_nil
        CP::PostgresAuthenticator.new(db, runtime).authenticate(metrics_token, org.id.to_s).should be_nil
      end
    end
  end
end
