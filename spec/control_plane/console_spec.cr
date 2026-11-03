require "./onboarding_spec"
require "../../src/services/control_plane/console"

module ConsoleSpec
  alias CP = JoobQUI::ControlPlane
  alias T = JoobQPro::Tenancy

  class Reader < CP::FleetReader
    getter calls = [] of String
    @lock = Mutex.new
    property failing : UUID? = nil

    def sample(environment : T::Environment) : JSON::Any
      @lock.synchronize { @calls << "#{environment.organization_id}:#{environment.id}:#{environment.credential_revision}" }
      raise IO::Error.new("driver error must stay private") if environment.id == failing
      JSON.parse({processed_total: 21, completed_total: 19, retries_total: 2, delayed: 3, dead: 1}.to_json)
    end
  end
end

if database_url = ENV["CONTROL_TEST_DATABASE_URL"]?
  describe "Console tenant APIs and browser credentials" do
    it "preserves token restrictions, projects safe fields, and authorizes account organization switching" do
      DB.open(database_url + "?max_pool_size=8") do |db|
        ConsoleSpec::CP::Migrations.run(db)
        box = ConsoleSpec::CP::SecretBox.new("test:#{Base64.strict_encode(Bytes.new(32, 7_u8))}")
        state = ConsoleSpec::CP::PostgresControlState.new(db, box)
        account = db.query_one("INSERT INTO accounts(email,username,password_hash) VALUES ($1,'console','unused') RETURNING id", "#{UUID.random}@example.test", as: Int64)
        orgs = Array.new(2) { state.organizations.create("console-#{UUID.random}", "Console") }
        orgs.each { |org| state.organizations.grant(org.id, account, ConsoleSpec::T::Role::Viewer) }
        environments = orgs.map { |org| state.environments.create(org.id, "prod", "Production", "rediss://acl:secret@redis.example") }
        db.exec("UPDATE environments SET probe_summary=$1::jsonb WHERE id=$2", {level: "Unverified", unexpected_secret: "do-not-return"}.to_json, environments.first.id)
        auth = ConsoleSpec::CP::PostgresAuthenticator.new(db)
        reader = ConsoleSpec::Reader.new
        fleet = ConsoleSpec::CP::FleetTelemetry.new(reader, TenantJobSpec::Limit.new)
        app = Azu::App.new
        ConsoleSpec::CP.register_api(app, ConsoleSpec::CP::SubmitJob.new(state.idempotency, TenantJobSpec::Limit.new, state.audit))
        ConsoleSpec::CP.register_console(app, ConsoleSpec::CP::ConsoleDirectory.new(ConsoleSpec::CP::PostgresOrganizationsReader.new(db), state.environments), fleet, ConsoleSpec::CP::PostgresBrowserSessions.new(db))
        client = Azu::Testing::Client.new(app, ConsoleSpec::CP.api_handlers(ConsoleSpec::CP::PostgresReadiness.new(db), "m" * 32, auth, state.environments, TenantJobSpec::Provider.new))
        token = auth.issue(orgs.first.id, account, environments.first.id)
        headers = HTTP::Headers{"Authorization" => "Bearer #{token}", "Content-Type" => "application/json"}
        begin
          response = client.post("/v1/console/session", headers: headers, body: "{}")
          response.status_code.should eq(200)
          response.body.should_not contain(token)
          cookie = response.headers["Set-Cookie"]
          cookie.should_not contain(token)
          cookie.should contain("HttpOnly")
          cookie.should contain("Secure")
          cookie.should contain("SameSite=Strict")
          JSON.parse(response.body)["organizations"].as_a.size.should eq(1)
          browser = HTTP::Headers{"Cookie" => cookie.split(';').first}
          listed = client.get("/v1/environments", headers: browser)
          listed.status_code.should eq(200)
          listed.body.should_not contain("secret")
          listed.body.should_not contain("sealed_credentials")
          listed.body.should_not contain("do-not-return")
          client.get("/v1/fleet?environment=#{environments.last.id}", headers: browser).status_code.should eq(404)
          reader.calls.should be_empty
          client.get("/v1/fleet", headers: browser).status_code.should eq(200)
          client.get("/v1/fleet", headers: browser).status_code.should eq(200)
          reader.calls.size.should eq(1)
          client.delete("/v1/console/session", headers: browser).status_code.should eq(403)
          browser["X-Requested-With"] = "joobqui"
          client.delete("/v1/console/session", headers: browser).status_code.should eq(200)
          client.get("/v1/environments", headers: browser).status_code.should eq(401)
          client.get("/v1/environments", headers: headers).status_code.should eq(200)
          reopened = client.post("/v1/console/session", headers: headers, body: "{}")
          child_cookie = HTTP::Headers{"Cookie" => reopened.headers["Set-Cookie"].split(';').first}
          auth.revoke(token)
          client.get("/v1/environments", headers: child_cookie).status_code.should eq(401)
          session = ConsoleSpec::CP::PostgresSessions.new(db).issue(account)
          session_headers = HTTP::Headers{"Authorization" => "Bearer #{session}", "X-Organization-ID" => orgs.first.id.to_s}
          identity = client.get("/v1/organizations", headers: session_headers)
          JSON.parse(identity.body)["organizations"].as_a.size.should eq(2)
          JSON.parse(identity.body)["organization_locked"].as_bool.should be_false
          session_headers["X-Organization-ID"] = orgs.last.id.to_s
          client.get("/v1/environments", headers: session_headers).body.should contain(environments.last.id.to_s)
          client.get("/v1/environments", headers: session_headers).body.should_not contain(environments.first.id.to_s)
          session_headers["X-Organization-ID"] = UUID.random.to_s
          client.get("/v1/environments", headers: session_headers).status_code.should eq(401)
        ensure
          client.close
        end
      end
    end

    it "isolates partial failures, revision caches and shared throttles across two applications" do
      DB.open(database_url + "?max_pool_size=8") do |db|
        ConsoleSpec::CP::Migrations.run(db)
        box = ConsoleSpec::CP::SecretBox.new("test:#{Base64.strict_encode(Bytes.new(32, 7_u8))}")
        state = ConsoleSpec::CP::PostgresControlState.new(db, box)
        account = db.query_one("INSERT INTO accounts(email,username,password_hash) VALUES ($1,'replica','unused') RETURNING id", "#{UUID.random}@example.test", as: Int64)
        org = state.organizations.create("replica-#{UUID.random}", "Replica")
        state.organizations.grant(org.id, account, ConsoleSpec::T::Role::Viewer)
        environments = Array.new(2) { |i| state.environments.create(org.id, "env-#{i}", "Environment #{i}", "rediss://acl:secret@redis.example") }
        auth = ConsoleSpec::CP::PostgresAuthenticator.new(db)
        headers = HTTP::Headers{"Authorization" => "Bearer #{auth.issue(org.id, account)}"}
        reader = ConsoleSpec::Reader.new
        reader.failing = environments.last.id
        clients = Array.new(2) do
          app = Azu::App.new
          ConsoleSpec::CP.register_console(app, ConsoleSpec::CP::ConsoleDirectory.new(ConsoleSpec::CP::PostgresOrganizationsReader.new(db), state.environments), ConsoleSpec::CP::FleetTelemetry.new(reader, ConsoleSpec::CP::PostgresRateLimits.new(db)), ConsoleSpec::CP::PostgresBrowserSessions.new(db))
          Azu::Testing::Client.new(app, ConsoleSpec::CP.api_handlers(ConsoleSpec::CP::PostgresReadiness.new(db), "m" * 32, auth, state.environments, TenantJobSpec::Provider.new))
        end
        begin
          result = clients.first.get("/v1/fleet", headers: headers)
          JSON.parse(result.body)["partial_failure"].as_bool.should be_true
          result.body.should_not contain("driver error")
          rows = JSON.parse(result.body)["environments"].as_a
          rows.first["counters"]["completed_total"].as_i.should eq(19)
          rows.last["counters"].raw.should be_nil
          db.exec("UPDATE environments SET credential_revision=credential_revision+1 WHERE id=$1", environments.first.id)
          clients.first.get("/v1/fleet", headers: headers).status_code.should eq(200)
          reader.calls.should contain("#{org.id}:#{environments.first.id}:2")
          statuses = Array.new(30) { |i| clients[i % 2].get("/v1/fleet", headers: headers).status_code }
          statuses.count(200).should eq(28)
          statuses.count(429).should eq(2)
        ensure
          clients.each(&.close)
        end
      end
    end
  end
end

module ConsoleSpec
  class BlockedReader < CP::FleetReader
    getter started = Channel(Nil).new(8)
    getter release = Channel(Nil).new(8)

    def sample(environment : T::Environment) : JSON::Any
      @started.send(nil)
      @release.receive
      JSON.parse({processed_total: 1, completed_total: 1, retries_total: 0, delayed: 0, dead: 0}.to_json)
    end
  end
end

describe "Fleet resource isolation" do
  it "limits simultaneous reads to eight across requests and marks capacity failures explicitly" do
    reader = ConsoleSpec::BlockedReader.new
    fleet = ConsoleSpec::CP::FleetTelemetry.new(reader, TenantJobSpec::Limit.new)
    org = UUID.random
    principal = ConsoleSpec::CP::Principal.new(org, 1_i64, ConsoleSpec::T::Role::Viewer)
    environments = Array.new(8) { |i| ConsoleSpec::T::Environment.new(UUID.random, org, "env-#{i}", "Env", "sealed", 1_i64, "connected", "{}") }
    done = Channel(String).new(1)
    spawn { done.send(fleet.call(principal, environments)) }
    8.times { reader.started.receive }
    pressure = JSON.parse(fleet.call(principal, environments))
    pressure["partial_failure"].as_bool.should be_true
    pressure["environments"].as_a.all? { |row| row["error"].as_s == "fleet_capacity_exhausted" }.should be_true
    8.times { reader.release.send(nil) }
    response = JSON.parse(done.receive)
    response["partial_failure"].as_bool.should be_false
    response["environments"].as_a.map { |row| row["environment"]["id"].as_s }.should eq(environments.map(&.id.to_s))
  end
end

if ENV["CONTROL_TLS_TEST"]? == "1"
  describe "Real TLS engine fleet counters" do
    it "reads fixed engine keys with bounded, read-only metric commands" do
      ctx = OpenSSL::SSL::Context::Client.new
      ctx.ca_certificates = ENV["CONTROL_TLS_CA_FILE"]? || "/tmp/joobqui-tls/ca.crt"
      connector = ConsoleSpec::CP::TLSRedisConnector.new(TLSJobSpec::FixturePolicy.new, ctx)
      port = ENV["CONTROL_TLS_TEST_PORT"]? || "6380"
      url = "rediss://worker:fixture-pass@redis-test.example:#{port}/4"
      box = ConsoleSpec::CP::SecretBox.new("test:#{Base64.strict_encode(Bytes.new(32, 7_u8))}")
      provider = ConsoleSpec::CP::RedisStoreProvider.new(box, connector)
      conn = connector.connect(ConsoleSpec::CP::RedisEndpoint.parse(url))
      org, id = UUID.random, UUID.random
      scope = ConsoleSpec::T::Scope.new(org, id)
      environment = ConsoleSpec::T::Environment.new(id, org, "metrics", "Metrics", box.seal(url, scope), 1_i64, "connected", "{}")
      begin
        conn.command(["HSET", "joobq:stats:total_completed", "global", "42"])
        conn.command(["HSET", "joobq:stats:total_processed", "global", "45"])
        values = ConsoleSpec::CP::RedisFleetReader.new(provider).sample(environment)
        values["completed_total"].as_i.should eq(42)
        values["processed_total"].as_i.should eq(45)
        values["dead"].as_i.should eq(0)
      ensure
        conn.close
        provider.close
      end
    end
  end
end
