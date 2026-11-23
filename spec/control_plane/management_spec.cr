require "./support"

alias MCP = JoobQUI::ControlPlane
alias MT = JoobQPro::Tenancy

if url = ENV["CONTROL_TEST_DATABASE_URL"]?
  describe "Tenant management HTTP and persistence" do
    db = DB.open(url + "?max_pool_size=12")
    MCP::Migrations.run(db)
    state = MCP::PostgresControlState.new(db)
    org = state.organizations.create("manage-#{UUID.random}", "Managed")
    other = state.organizations.create("foreign-#{UUID.random}", "Foreign")
    admin = ControlPlaneSpec.account(db, "admin")
    member_email = "#{UUID.random}@example.test"
    member = ControlPlaneSpec.account(db, "member", member_email)
    state.organizations.grant(org.id, admin, MT::Role::Admin)
    state.organizations.grant(org.id, member, MT::Role::Viewer)
    state.organizations.grant(other.id, member, MT::Role::Admin)
    env = ControlPlaneSpec.environment(db, org.id, "prod")
    auth = MCP::PostgresAuthenticator.new(db)
    admin_token = auth.issue(org.id, admin)
    viewer_token = auth.issue(org.id, member)
    headers = ControlPlaneSpec.headers(admin_token)
    viewer_headers = ControlPlaneSpec.headers(viewer_token)
    limited_headers = ControlPlaneSpec.headers(auth.issue(org.id, admin, env.id))
    limits = ControlPlaneSpec::Limit.new
    app = Azu::App.new
    # An address that is not a member is invited by mail (spec/control_plane/invitations_spec.cr covers the invitation).
    invitation_mailer = JoobQUI::SmtpClient.new("127.0.0.1", 1, "", "", "portal@example.test", "JoobQ", JoobQUI::SmtpClient::Security::None)
    invitations = MCP::Invitations.new(db, invitation_mailer, "https://portal.example", limits)
    MCP.register_management(app, MCP::TenantManagement.new(MCP::PostgresManagement.new(db, invitations), limits), invitations, limits)
    client = Azu::Testing::Client.new(app, MCP.api_handlers(MCP::PostgresReadiness.new(db), "m" * 32, auth))
    Spec.after_suite { client.close; db.close }

    it "restricts organization administration to unrestricted admin tokens" do
      %w[access audit].each { |r| client.get("/v1/tenant/#{r}", headers: viewer_headers).status_code.should eq(403) }
      %w[access audit settings security].each { |r| client.get("/v1/tenant/#{r}", headers: limited_headers).status_code.should eq(403) }
      client.put("/v1/tenant/access/#{member}", headers: viewer_headers, body: {email: member_email, role: "admin"}.to_json).status_code.should eq(403)
      client.put("/v1/tenant/settings", headers: viewer_headers, body: {name: "No", revision: 1}.to_json).status_code.should eq(403)
    end

    it "shows only the selected organization and never exposes credentials" do
      response = client.get("/v1/tenant/settings", headers: headers)
      response.status_code.should eq(200)
      settings = JSON.parse(response.body)
      settings["organization"]["id"].as_s.should eq(org.id.to_s)
      response.body.should_not contain("sealed_credentials")
      response.body.should_not contain("rediss://")
      response.body.should_not contain(other.id.to_s)
      body = client.get("/v1/tenant/security", headers: viewer_headers).body
      body.should_not contain(admin_token)
      body.should_not contain("token_hash")
    end

    it "updates settings with compare-and-swap" do
      revision = JSON.parse(client.get("/v1/tenant/settings", headers: headers).body)["organization"]["revision"].as_i64
      client.put("/v1/tenant/settings", headers: headers, body: {name: "Renamed", revision: revision}.to_json).status_code.should eq(200)
      client.put("/v1/tenant/settings", headers: headers, body: {name: "Lost update", revision: revision}.to_json).status_code.should eq(409)
      JSON.parse(client.get("/v1/tenant/settings", headers: headers).body)["organization"]["name"].as_s.should eq("Renamed")
    end

    it "serializes concurrent settings edits so only one expected revision wins" do
      revision = JSON.parse(client.get("/v1/tenant/settings", headers: headers).body)["organization"]["revision"].as_i64
      adapter = MCP::PostgresManagement.new(db)
      principal = MCP::Principal.new(org.id, admin, MT::Role::Admin)
      results = Channel(Int32).new(2)
      2.times do |i|
        spawn do
          begin
            adapter.change(principal, "settings", "save", "", JSON.parse({name: "Concurrent #{i}", revision: revision}.to_json))
            results.send(200)
          rescue ex : MCP::ApiFailure
            results.send(ex.http_status)
          end
        end
      end
      [results.receive, results.receive].sort.should eq([200, 409])
    end

    it "issues a once-only scoped token and revokes it" do
      result = client.post("/v1/tenant/security/tokens", headers: headers, body: {environment_id: env.id.to_s}.to_json)
      result.status_code.should eq(200)
      created = JSON.parse(result.body)
      token = created["token"].as_s
      client.get("/v1/tenant/security", headers: headers).body.should_not contain(token)
      client.delete("/v1/tenant/security/tokens/#{created["id"].as_s}", headers: headers, body: "{}").status_code.should eq(200)
      client.delete("/v1/tenant/security/tokens/#{created["id"].as_s}", headers: headers, body: "{}").status_code.should eq(404)
    end

    it "protects own administrator membership and revokes removed members without affecting other organizations" do
      own_email = db.query_one("SELECT email FROM accounts WHERE id=$1", admin, as: String)
      client.put("/v1/tenant/access/#{admin}", headers: headers, body: {email: own_email, role: "viewer"}.to_json).status_code.should eq(409)
      client.put("/v1/tenant/access/#{member}", headers: headers, body: {email: member_email, role: "operator"}.to_json).status_code.should eq(200)
      client.delete("/v1/tenant/access/#{member}", headers: headers, body: "{}").status_code.should eq(200)
      auth.authenticate(viewer_token, nil).should be_nil
      state.organizations.membership(other.id, member).not_nil!.role.should eq(MT::Role::Admin)
      client.delete("/v1/tenant/access/#{member}", headers: headers, body: "{}").status_code.should eq(404)
      rows = JSON.parse(client.get("/v1/tenant/audit", headers: headers).body)["items"].as_a
      rows.any? { |r| r["action"].as_s == "access.remove:#{member}" }.should be_true
      rows.any? { |r| r["action"].as_s == "access.role:#{member}:viewer->operator" }.should be_true
    end

    it "adds no account by its address, verified or not: it is invited, with the same answer either way" do
      email = "unverified-#{UUID.random}@example.test"
      pending = ControlPlaneSpec.account(db, "pending", email)
      db.exec("UPDATE accounts SET email_verified=false WHERE id=$1", pending)
      first = client.put("/v1/tenant/access/#{pending}", headers: headers, body: {email: email, role: "viewer"}.to_json)
      db.exec("UPDATE accounts SET email_verified=true WHERE id=$1", pending)
      second = client.put("/v1/tenant/access/#{pending}", headers: headers, body: {email: email, role: "viewer"}.to_json)
      [first, second].map { |answer| {answer.status_code, answer.body} }.uniq.should eq([{200, %({"invited":true})}])
      state.organizations.membership(org.id, pending).should be_nil
    end

    it "stores and lists the role an admin gives a member, and ends its sessions when it is demoted" do
      member_row = ->(page : String) { JSON.parse(page)["items"].as_a.find! { |r| r["id"].as_s == member.to_s } }
      # An earlier example removed the member; put it back as an accepted invitation would.
      state.organizations.grant(org.id, member, MT::Role::Viewer)
      client.put("/v1/tenant/access/#{member}", headers: headers, body: {email: member_email, role: "operator"}.to_json).status_code.should eq(200)
      row = member_row.call(client.get("/v1/tenant/access", headers: headers).body)
      row["role"].as_s.should eq("operator")
      row["role_locked"].as_bool.should be_true
      state.organizations.membership(org.id, member).not_nil!.role.should eq(MT::Role::Operator)
      state.organizations.membership(other.id, member).not_nil!.role.should eq(MT::Role::Admin)

      operator_token = auth.issue(org.id, member)
      client.get("/v1/tenant/access", headers: ControlPlaneSpec.headers(operator_token)).status_code.should eq(403)
      client.put("/v1/tenant/access/#{member}", headers: headers, body: {email: member_email, role: "viewer"}.to_json).status_code.should eq(200)
      auth.authenticate(operator_token, nil).should be_nil
      member_row.call(client.get("/v1/tenant/access", headers: headers).body)["role"].as_s.should eq("viewer")

      kept = auth.issue(org.id, member)
      client.put("/v1/tenant/access/#{member}", headers: headers, body: {email: member_email, role: "viewer"}.to_json).status_code.should eq(200)
      auth.authenticate(kept, nil).should_not be_nil # an unchanged role keeps the member's sessions
      client.put("/v1/tenant/access/#{member}", headers: headers, body: {email: member_email, role: "operator"}.to_json).status_code.should eq(200)
      auth.authenticate(kept, nil).should_not be_nil # so does a promotion
      client.put("/v1/tenant/access/#{member}", headers: headers, body: {email: member_email, role: "viewer"}.to_json).status_code.should eq(200)
      auth.authenticate(kept, nil).should be_nil

      client.put("/v1/tenant/access/#{member}", headers: headers, body: {email: member_email}.to_json).status_code.should eq(422)
      client.put("/v1/tenant/access/#{member}", headers: headers, body: {email: member_email, role: "owner"}.to_json).status_code.should eq(422)
      member_row.call(client.get("/v1/tenant/access", headers: headers).body)["role"].as_s.should eq("viewer")
    end

    it "demotes an administrator while another admin remains" do
      client.put("/v1/tenant/access/#{member}", headers: headers, body: {email: member_email, role: "admin"}.to_json).status_code.should eq(200)
      state.organizations.membership(org.id, member).not_nil!.role.should eq(MT::Role::Admin)
      client.put("/v1/tenant/access/#{member}", headers: headers, body: {email: member_email, role: "viewer"}.to_json).status_code.should eq(200)
      state.organizations.membership(org.id, member).not_nil!.role.should eq(MT::Role::Viewer)
    end

    it "bounds mutation bodies, rejects unknown fields, validates paging and rate limits" do
      client.put("/v1/tenant/settings", headers: headers, body: {name: "x" * 65537, revision: 1}.to_json).status_code.should eq(413)
      client.put("/v1/tenant/settings", headers: headers, body: {name: "Bad", revision: 2, sealed_credentials: "bad"}.to_json).status_code.should eq(422)
      client.get("/v1/tenant/audit?offset=100001", headers: headers).status_code.should eq(422)
      limits.enabled = false
      begin
        client.get("/v1/tenant/settings", headers: headers).status_code.should eq(429)
      ensure
        limits.enabled = true
      end
    end
  end
end
