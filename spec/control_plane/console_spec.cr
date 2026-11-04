require "./support"

alias CCP = JoobQUI::ControlPlane

if database_url = ENV["CONTROL_TEST_DATABASE_URL"]?
  describe "Console session and organization APIs" do
    it "exchanges a bearer token for a scoped browser session and authorizes organization switching" do
      DB.open(database_url + "?max_pool_size=8") do |db|
        CCP::Migrations.run(db)
        state = CCP::PostgresControlState.new(db, ControlPlaneSpec.box)
        account = ControlPlaneSpec.account(db, "console")
        orgs = Array.new(2) { state.organizations.create("console-#{UUID.random}", "Console") }
        orgs.each { |org| state.organizations.grant(org.id, account, ControlPlaneSpec::T::Role::Viewer) }
        environment = state.environments.create(orgs.first.id, "prod", "Production", "rediss://acl:secret@redis.example")
        auth = CCP::PostgresAuthenticator.new(db)
        app = Azu::App.new
        CCP.register_console(app, CCP::ConsoleDirectory.new(CCP::PostgresOrganizationsReader.new(db)), CCP::PostgresBrowserSessions.new(db))
        client = Azu::Testing::Client.new(app, CCP.api_handlers(CCP::PostgresReadiness.new(db), "m" * 32, auth))
        token = auth.issue(orgs.first.id, account, environment.id)
        headers = HTTP::Headers{"Authorization" => "Bearer #{token}", "Content-Type" => "application/json"}
        begin
          # The browser session never carries or echoes the bearer token.
          response = client.post("/v1/console/session", headers: headers, body: "{}")
          response.status_code.should eq(200)
          response.body.should_not contain(token)
          cookie = response.headers["Set-Cookie"]
          cookie.should_not contain(token)
          cookie.should contain("HttpOnly")
          cookie.should contain("Secure")
          cookie.should contain("SameSite=Strict")
          opened = JSON.parse(response.body)
          opened["organizations"].as_a.size.should eq(1) # an environment-scoped token is locked to its organization
          opened["environment_id"].as_s.should eq(environment.id.to_s)
          opened["role"].as_s.should eq("viewer")

          browser = HTTP::Headers{"Cookie" => cookie.split(';').first}
          current = client.get("/v1/console/session", headers: browser)
          current.status_code.should eq(200)
          current.body.should_not contain("secret")
          current.body.should_not contain("sealed_credentials")
          client.get("/v1/organizations", headers: browser).status_code.should eq(200)

          # Closing the cookie session needs the CSRF header and ends only that session.
          client.delete("/v1/console/session", headers: browser).status_code.should eq(403)
          browser["X-Requested-With"] = "joobqui"
          client.delete("/v1/console/session", headers: browser).status_code.should eq(200)
          client.get("/v1/console/session", headers: browser).status_code.should eq(401)
          client.get("/v1/console/session", headers: headers).status_code.should eq(200)

          # A child browser session dies with its parent token.
          reopened = client.post("/v1/console/session", headers: headers, body: "{}")
          child = HTTP::Headers{"Cookie" => reopened.headers["Set-Cookie"].split(';').first}
          auth.revoke(token)
          client.get("/v1/console/session", headers: child).status_code.should eq(401)

          # An account session lists every organization and switches only to ones it belongs to.
          session = CCP::PostgresSessions.new(db).issue(account)
          session_headers = HTTP::Headers{"Authorization" => "Bearer #{session}", "X-Organization-ID" => orgs.first.id.to_s}
          identity = JSON.parse(client.get("/v1/organizations", headers: session_headers).body)
          identity["organizations"].as_a.size.should eq(2)
          identity["organization_locked"].as_bool.should be_false
          session_headers["X-Organization-ID"] = orgs.last.id.to_s
          JSON.parse(client.get("/v1/console/session", headers: session_headers).body)["organization_id"].as_s.should eq(orgs.last.id.to_s)
          session_headers["X-Organization-ID"] = UUID.random.to_s
          client.get("/v1/console/session", headers: session_headers).status_code.should eq(401)
        ensure
          client.close
        end
      end
    end
  end
end
