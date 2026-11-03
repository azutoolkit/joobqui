require "./flows_spec"
require "../../src/endpoints/control_plane/identity_endpoints"

if url = ENV["CONTROL_TEST_DATABASE_URL"]?
  describe "Authly HTTP integration" do
    it "accepts Basic and form client authentication, enforces scopes, and denies disabled grants" do
      DB.open(url) do |db|
        runtime, state, account, org, mfa, login = IdentitySpec.fixture(db)
        client, secret = runtime.clients.create("http-client", org.id, account, nil, "console:read")
        app = Azu::App.new
        CP.register_identity(app, db, runtime, CP::PostgresRateLimits.new(db), mfa, login)
        handlers = [CP::ApiBoundary.new, CP::AuthHandler.new(CP::PostgresAuthenticator.new(db, runtime))] of HTTP::Handler
        http = Azu::Testing::Client.new(app, handlers)
        form = HTTP::Headers{"Content-Type" => "application/x-www-form-urlencoded"}
        credentials = URI::Params{"grant_type" => "client_credentials", "client_id" => client.id.to_s, "client_secret" => secret, "scope" => "console:read"}
        granted = http.post("/oauth/token", headers: form, body: credentials.to_s)
        granted.status_code.should eq 200
        granted.headers["Cache-Control"].should eq "no-store"
        access = JSON.parse(granted.body)["access_token"].as_s
        JSON.parse(granted.body)["refresh_token"]?.should be_nil
        basic = form.dup
        basic["Authorization"] = "Basic #{Base64.strict_encode("#{client.id}:#{secret}")}"
        http.post("/oauth/token", headers: basic, body: "grant_type=client_credentials&scope=console%3Aread").status_code.should eq 200
        http.post("/oauth/token", headers: basic, body: "grant_type=client_credentials&scope=console%3Awrite").status_code.should eq 400
        %w[password refresh_token implicit urn:ietf:params:oauth:grant-type:device_code].each do |grant|
          http.post("/oauth/token", headers: basic, body: URI::Params{"grant_type" => grant}.to_s).status_code.should eq 400
        end
        bearer = HTTP::Headers{"Authorization" => "Bearer #{access}", "X-Organization-ID" => org.id.to_s}
        http.get("/auth/mfa", headers: bearer).status_code.should eq 403
        inspection = http.post("/oauth/introspect", headers: basic, body: URI::Params{"token" => access}.to_s)
        JSON.parse(inspection.body)["active"].as_bool.should be_true
        http.post("/oauth/revoke", headers: basic, body: URI::Params{"token" => access}.to_s).status_code.should eq 200
        JSON.parse(http.post("/oauth/introspect", headers: basic, body: URI::Params{"token" => access}.to_s).body)["active"].as_bool.should be_false
        metadata = JSON.parse(http.get("/.well-known/openid-configuration").body)
        metadata["grant_types_supported"].as_a.map(&.as_s).should eq %w[authorization_code client_credentials]
        metadata["registration_endpoint"]?.should be_nil
      ensure
        http.try(&.close)
      end
    end

    it "verifies existing Authly JWTs when issuance is paused and retains retiring signing keys in JWKS" do
      DB.open(url) do |db|
        runtime, state, account, org, mfa, login = IdentitySpec.fixture(db)
        browser, _ = login.finish(account, org.id.to_s)
        original = runtime.settings
        reader_env = {
          "JOOBQUI_AUTH_MODE" => "authly", "JOOBQUI_AUTH_ISSUE" => "false",
          "JOOBQUI_AUTH_ISSUER" => original.issuer, "JOOBQUI_AUTH_KEY_ID" => original.key_id,
          "JOOBQUI_AUTH_SIGNING_KEY" => original.signing_key, "JOOBQUI_AUTH_PUBLIC_KEYS" => original.public_keys.to_json,
        }
        reader = JoobQUI::Identity::Runtime.new(db, JoobQUI::Identity::Settings.new(reader_env))
        CP::PostgresAuthenticator.new(db, reader).authenticate(browser, org.id.to_s).should_not be_nil
        expect_raises(Authly::VerificationUnavailable) { reader.issue("test", "account:#{account}", "console:read", "api", Time.utc + 1.minute) }
        key = OpenSSL::PKey::RSA.new(2048)
        rotated_env = reader_env.merge({"JOOBQUI_AUTH_ISSUE" => "true", "JOOBQUI_AUTH_KEY_ID" => "next", "JOOBQUI_AUTH_SIGNING_KEY" => key.to_pem, "JOOBQUI_AUTH_PUBLIC_KEYS" => original.public_keys.merge({"next" => key.public_key.to_pem}).to_json})
        rotated = JoobQUI::Identity::Runtime.new(db, JoobQUI::Identity::Settings.new(rotated_env))
        rotated.verify(browser, "api").should_not be_nil
        Authly::JWKS.new.keys.map(&.["kid"]).sort.should eq ["next", "test"]
        JoobQUI::Identity::Runtime.new(db, JoobQUI::Identity::Settings.new(rotated_env.merge({"JOOBQUI_AUTH_PUBLIC_KEYS" => {"next" => key.public_key.to_pem}.to_json}), track_current: false)).verify(browser, "api").should be_nil
      ensure
        runtime.try(&.configure_authly!)
      end
    end
  end
end
