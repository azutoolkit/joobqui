require "./operations_spec"

alias MCP = JoobQUI::ControlPlane
alias MT = JoobQPro::Tenancy

module ManagementAlertSpec
  class Engine < TenantJobSpec::Engine
    property fail = false

    def telemetry : JSON::Any
      raise MCP::ApiFailure.new(503, "fixture_outage") if fail
      JSON.parse(%({"dead":12}))
    end
  end

  class Lease < MCP::StoreLease
    getter store : Engine

    def initialize(@store, @release : Proc(Nil)); end

    def close : Nil
      @release.call
    end
  end

  class Provider < MCP::StoreProvider
    getter engine = Engine.new
    getter acquisitions = 0
    getter releases = 0

    def acquire(environment : MT::Environment) : MCP::StoreLease
      @acquisitions += 1
      Lease.new(engine, -> { @releases += 1; nil })
    end
  end
end

if url = ENV["CONTROL_TEST_DATABASE_URL"]?
  describe "Tenant management HTTP and persistence" do
    db = DB.open(url + "?max_pool_size=12")
    MCP::Migrations.run(db)
    box = MCP::SecretBox.new("test:#{Base64.strict_encode(Bytes.new(32, 7_u8))}")
    state = MCP::PostgresControlState.new(db, box)
    org = state.organizations.create("manage-#{UUID.random}", "Managed")
    other = state.organizations.create("foreign-#{UUID.random}", "Foreign")
    admin = db.query_one("INSERT INTO accounts(email,username,password_hash) VALUES($1,'admin','unused') RETURNING id", "#{UUID.random}@example.test", as: Int64)
    member_email = "#{UUID.random}@example.test"
    member = db.query_one("INSERT INTO accounts(email,username,password_hash) VALUES($1,'member','unused') RETURNING id", member_email, as: Int64)
    state.organizations.grant(org.id, admin, MT::Role::Admin)
    state.organizations.grant(org.id, member, MT::Role::Viewer)
    state.organizations.grant(other.id, member, MT::Role::Admin)
    env = state.environments.create(org.id, "prod", "Production", "rediss://acl:secret@redis.example")
    foreign = state.environments.create(other.id, "prod", "Foreign", "rediss://acl:secret@redis.example")
    auth = MCP::PostgresAuthenticator.new(db)
    admin_token = auth.issue(org.id, admin)
    viewer_token = auth.issue(org.id, member)
    headers = TenantJobSpec.headers(admin_token)
    viewer_headers = TenantJobSpec.headers(viewer_token)
    limited_headers = TenantJobSpec.headers(auth.issue(org.id, admin, env.id))
    app = Azu::App.new
    MCP.register_management(app, MCP::TenantManagement.new(MCP::PostgresManagement.new(db), TenantJobSpec::Limit.new))
    provider = TO::Provider.new
    client = Azu::Testing::Client.new(app, MCP.api_handlers(MCP::PostgresReadiness.new(db), "m" * 32, auth, state.environments, provider))
    Spec.after_suite { client.close; db.close }

    it "restricts organization administration before touching customer Redis" do
      %w[access audit].each { |r| client.get("/v1/tenant/#{r}", headers: viewer_headers).status_code.should eq(403) }
      %w[access audit settings security alerts].each { |r| client.get("/v1/tenant/#{r}", headers: limited_headers).status_code.should eq(403) }
      client.post("/v1/tenant/access", headers: viewer_headers, body: {email: member_email, role: "admin"}.to_json).status_code.should eq(403)
      provider.acquisitions.should eq(0)
    end

    it "lists only the selected organization and never exposes credentials" do
      response = client.get("/v1/tenant/settings", headers: headers)
      response.status_code.should eq(200)
      response.body.should_not contain("sealed_credentials")
      response.body.should_not contain("rediss://")
      response.body.should_not contain(foreign.id.to_s)
      client.get("/v1/tenant/alerts?environment=#{foreign.id}", headers: headers).status_code.should eq(404)
      body = client.get("/v1/tenant/security", headers: viewer_headers).body
      body.should_not contain(admin_token)
      body.should_not contain("token_hash")
    end

    it "updates settings with compare-and-swap and refuses foreign environment edits" do
      result = client.patch("/v1/tenant/settings", headers: headers, body: {name: "Renamed", revision: 1}.to_json)
      result.status_code.should eq(200)
      client.patch("/v1/tenant/settings", headers: headers, body: {name: "Lost update", revision: 1}.to_json).status_code.should eq(409)
      client.patch("/v1/tenant/settings/environments/#{foreign.id}", headers: headers, body: {name: "No", revision: 1, enabled: false}.to_json).status_code.should eq(404)
      client.patch("/v1/tenant/settings/environments/#{env.id}", headers: headers, body: {name: "Production renamed", revision: 1, enabled: false}.to_json).status_code.should eq(200)
      state.environments.find(MT::Scope.new(org.id, env.id)).not_nil!.status.should eq("disabled")
    end

    it "serializes concurrent settings edits so only one expected revision wins" do
      adapter = MCP::PostgresManagement.new(db)
      principal = MCP::Principal.new(org.id, admin, MT::Role::Admin)
      results = Channel(Int32).new(2)
      2.times do |i|
        spawn do
          begin
            adapter.change(principal, "settings", "save", "", JSON.parse({name: "Concurrent #{i}", revision: 2}.to_json))
            results.send(200)
          rescue ex : MCP::ApiFailure
            results.send(ex.http_status)
          end
        end
      end
      [results.receive, results.receive].sort.should eq([200, 409])
    end

    it "issues a once-only scoped token and shares revocation across authenticators" do
      result = client.post("/v1/tenant/security/tokens", headers: headers, body: {environment_id: env.id.to_s}.to_json)
      result.status_code.should eq(200)
      created = JSON.parse(result.body)
      token = created["token"].as_s
      auth.authenticate(token, nil).not_nil!.environment_id.should eq(env.id)
      client.get("/v1/tenant/security", headers: headers).body.should_not contain(token)
      client.delete("/v1/tenant/security/tokens/#{created["id"].as_s}", headers: headers, body: "{}").status_code.should eq(200)
      MCP::PostgresAuthenticator.new(db).authenticate(token, nil).should be_nil
      client.post("/v1/tenant/security/tokens", headers: headers, body: {environment_id: foreign.id.to_s}.to_json).status_code.should eq(404)
    end

    it "manages threshold revisions and ignores observations from obsolete rules" do
      id = UUID.random
      body = {environment_id: env.id.to_s, name: "DLQ", metric: "dead", threshold: 10, enabled: true, revision: 0}.to_json
      client.put("/v1/tenant/alerts/#{id}", headers: headers, body: body).status_code.should eq(200)
      client.put("/v1/tenant/alerts/#{id}", headers: headers, body: body).status_code.should eq(409)
      foreign_body = {environment_id: foreign.id.to_s, name: "DLQ", metric: "dead", threshold: 1, enabled: true, revision: 0}.to_json
      client.put("/v1/tenant/alerts/#{UUID.random}", headers: headers, body: foreign_body).status_code.should eq(404)
      observations = MCP::PostgresAlertObservations.new(db)
      target = MCP::AlertTarget.new(id, org.id, env.id, 1_i64, "{}")
      observations.observe(target, %({"status":"firing","value":12}))
      row = JSON.parse(client.get("/v1/tenant/alerts?environment=#{env.id}", headers: headers).body)["items"][0]
      row["observation"]["status"].as_s.should eq("firing")
      observations.observe(MCP::AlertTarget.new(id, org.id, env.id, 0_i64, "{}"), %({"status":"healthy"}))
      client.get("/v1/tenant/alerts?environment=#{env.id}", headers: headers).body.should contain("firing")
      client.delete("/v1/tenant/alerts/#{id}", headers: headers, body: {environment_id: env.id.to_s, revision: 1}.to_json).status_code.should eq(200)
    end

    it "protects own administrator membership and revokes removed members without affecting other organizations" do
      own_email = db.query_one("SELECT email FROM accounts WHERE id=$1", admin, as: String)
      client.post("/v1/tenant/access", headers: headers, body: {email: own_email, role: "viewer"}.to_json).status_code.should eq(409)
      client.post("/v1/tenant/access", headers: headers, body: {email: member_email, role: "operator"}.to_json).status_code.should eq(200)
      auth.authenticate(viewer_token, nil).not_nil!.role.should eq(MT::Role::Operator)
      client.delete("/v1/tenant/access/#{member}", headers: headers, body: "{}").status_code.should eq(200)
      auth.authenticate(viewer_token, nil).should be_nil
      state.organizations.membership(other.id, member).not_nil!.role.should eq(MT::Role::Admin)
      rows = JSON.parse(client.get("/v1/tenant/audit", headers: headers).body)["items"].as_a
      rows.should_not be_empty
      rows.any? { |r| r["action"].as_s == "access.remove" }.should be_true
    end

    it "evaluates thresholds and fails unverified on outages while always releasing borrowed stores" do
      id = UUID.random
      definition = %({"name":"Threshold","metric":"dead","threshold":10,"enabled":true})
      db.exec("INSERT INTO control_alert_rules(id,organization_id,environment_id,definition) VALUES($1,$2,$3,$4::jsonb)", id, org.id, env.id, definition)
      observations = MCP::PostgresAlertObservations.new(db)
      alert_provider = ManagementAlertSpec::Provider.new
      evaluator = MCP::AlertEvaluator.new(observations, state.environments, alert_provider, state.leadership)
      target = MCP::AlertTarget.new(id, org.id, env.id, 1_i64, definition)
      evaluator.evaluate(target)
      db.query_one("SELECT observation->>'status' FROM control_alert_rules WHERE id=$1", id, as: String).should eq("unverified")
      alert_provider.acquisitions.should eq(0)
      db.exec("UPDATE environments SET status='connected' WHERE organization_id=$1 AND id=$2", org.id, env.id)
      evaluator.evaluate(target)
      db.query_one("SELECT observation->>'status' FROM control_alert_rules WHERE id=$1", id, as: String).should eq("firing")
      alert_provider.engine.fail = true
      evaluator.evaluate(target)
      db.query_one("SELECT observation->>'status' FROM control_alert_rules WHERE id=$1", id, as: String).should eq("unverified")
      alert_provider.acquisitions.should eq(alert_provider.releases)
      db.exec("DELETE FROM control_alert_rules WHERE id=$1", id)
    end

    it "bounds mutation bodies, rejects unknown fields and validates paging" do
      client.patch("/v1/tenant/settings", headers: headers, body: {name: "x" * 65537, revision: 1}.to_json).status_code.should eq(413)
      client.put("/v1/tenant/alerts/#{UUID.random}", headers: headers, body: "[" * 25 + "0" + "]" * 25).status_code.should eq(422)
      client.patch("/v1/tenant/settings", headers: headers, body: {name: "Bad", revision: 2, sealed_credentials: "bad"}.to_json).status_code.should eq(422)
      client.get("/v1/tenant/audit?offset=100001", headers: headers).status_code.should eq(422)
    end
  end
end
