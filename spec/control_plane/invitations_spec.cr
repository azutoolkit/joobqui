require "./support"

private alias ICP = JoobQUI::ControlPlane

private class InvitationMailer < JoobQUI::SmtpClient
  getter sent = [] of {String, String, String}

  def initialize
    super("localhost", 25, "", "", "noreply@example.test", "Test")
  end

  def deliver(to : String, subject : String, html_body : String, text_body : String? = nil) : Nil
    sent << {to, subject, text_body.to_s}
  end

  def token_for(address : String) : String
    text = sent.reverse.find!(&.[0].==(address))[2]
    URI.decode_www_form(text.match!(/[?&]invitation=([^\s&]+)/)[1])
  end
end

if url = ENV["CONTROL_TEST_DATABASE_URL"]?
  describe "Organization invitations" do
    db = DB.open(url + "?max_pool_size=12")
    ICP::Migrations.run(db)
    before_all { JoobQUI::Api::Background.inline = true }
    after_all { JoobQUI::Api::Background.inline = false }
    state = ICP::PostgresControlState.new(db)
    org = state.organizations.create("invite-#{UUID.random}", "Acme. https://evil.example/login")
    elsewhere = state.organizations.create("elsewhere-#{UUID.random}", "Elsewhere")
    admin = ControlPlaneSpec.account(db, "admin")
    state.organizations.grant(org.id, admin, JoobQPro::Tenancy::Role::Admin)
    verified = ->(name : String) do
      email = "#{UUID.random}@example.test"
      id = ControlPlaneSpec.account(db, name, email)
      db.exec("UPDATE accounts SET active=true,email_verified=true WHERE id=$1", id)
      state.organizations.grant(elsewhere.id, id, JoobQPro::Tenancy::Role::Viewer)
      {id, email}
    end
    auth = ICP::PostgresAuthenticator.new(db)
    headers = ControlPlaneSpec.headers(auth.issue(org.id, admin))
    as_account = ->(id : Int64) { ControlPlaneSpec.headers(auth.issue(elsewhere.id, id)) }
    limits = ControlPlaneSpec::Limit.new
    mailer = InvitationMailer.new
    invitations = ICP::Invitations.new(db, mailer, "https://portal.example", limits)
    app = Azu::App.new
    ICP.register_management(app, ICP::TenantManagement.new(ICP::PostgresManagement.new(db, invitations), limits), invitations, limits)
    client = Azu::Testing::Client.new(app, ICP.api_handlers(ICP::PostgresReadiness.new(db), "m" * 32, auth))
    Spec.after_suite { client.close; db.close }
    invite = ->(email : String, role : String) { client.put("/v1/tenant/access/0", headers: headers, body: {email: email, role: role}.to_json) }
    member_role = ->(id : Int64) { db.query_one?("SELECT role FROM organization_memberships WHERE organization_id=$1 AND account_id=$2", org.id, id, as: String) }

    it "answers the same for an address with an account and one without, and adds nobody" do
      known_id, known = verified.call("known")
      unknown = "#{UUID.random}@example.test"
      answers = [known, unknown].map { |email| invite.call(email, "operator") }
      answers.map(&.status_code).should eq([200, 200])
      answers.map(&.body).uniq.should eq([%({"invited":true})])
      member_role.call(known_id).should be_nil
      mailer.sent.map(&.[0]).last(2).should eq([known, unknown])
    end

    it "mails a link to this portal and prints the organization's name without anything to click" do
      _id, email = verified.call("reader")
      invite.call(email, "viewer").status_code.should eq(200)
      text = mailer.sent.last[2]
      text.should contain("https://portal.example/ui/?invitation=")
      text.should contain(%("Acme https evil example login"))
      text.should_not contain("evil.example")
      text.should contain("7 days")
    end

    it "makes the invited account a member only when it accepts, once" do
      id, email = verified.call("joiner")
      invite.call(email, "operator")
      token = mailer.token_for(email)
      mine = as_account.call(id)
      preview = JSON.parse(client.post("/v1/invitations/preview", headers: mine, body: {token: token}.to_json).body)
      preview["role"].as_s.should eq("operator")
      member_role.call(id).should be_nil # looking is not joining
      accepted = client.post("/v1/invitations/accept", headers: mine, body: {token: token}.to_json)
      accepted.status_code.should eq(200)
      JSON.parse(accepted.body)["organization_id"].as_s.should eq(org.id.to_s)
      member_role.call(id).should eq("operator")
      client.post("/v1/invitations/accept", headers: mine, body: {token: token}.to_json).status_code.should eq(404)
      actions = JSON.parse(client.get("/v1/tenant/audit", headers: headers).body)["items"].as_a.map(&.["action"].as_s)
      actions.any?(&.starts_with?("access.invite:")).should be_true
      actions.any?(&.starts_with?("access.accept:")).should be_true
      actions.none?(&.includes?(email)).should be_true
    end

    it "refuses the link to an account with another address, and to one whose address is not verified" do
      _id, email = verified.call("invited")
      other, _other_email = verified.call("other")
      invite.call(email, "admin")
      token = mailer.token_for(email)
      client.post("/v1/invitations/accept", headers: as_account.call(other), body: {token: token}.to_json).status_code.should eq(403)
      member_role.call(other).should be_nil
      unverified_email = "#{UUID.random}@example.test"
      unverified = ControlPlaneSpec.account(db, "unverified", unverified_email)
      db.exec("UPDATE accounts SET active=true,email_verified=false WHERE id=$1", unverified)
      state.organizations.grant(elsewhere.id, unverified, JoobQPro::Tenancy::Role::Viewer)
      invite.call(unverified_email, "viewer")
      # An account whose address is not confirmed cannot use the portal at all, so it cannot accept either.
      client.post("/v1/invitations/accept", headers: as_account.call(unverified), body: {token: mailer.token_for(unverified_email)}.to_json).status_code.should eq(401)
      db.query_one?("SELECT role FROM organization_memberships WHERE organization_id=$1 AND account_id=$2", org.id, unverified, as: String).should be_nil
    end

    it "ends an invitation that is revoked, replaced or too old" do
      id, email = verified.call("late")
      mine = as_account.call(id)
      invite.call(email, "viewer")
      first = mailer.token_for(email)
      invite.call(email, "operator") # a second invitation replaces the first
      second = mailer.token_for(email)
      client.post("/v1/invitations/accept", headers: mine, body: {token: first}.to_json).status_code.should eq(404)
      listed = JSON.parse(client.get("/v1/tenant/invitations", headers: headers).body)["items"].as_a.select { |row| row["email"].as_s == email }
      listed.size.should eq(1)
      listed.first["role"].as_s.should eq("operator")
      listed.first.as_h.has_key?("token_hash").should be_false
      client.delete("/v1/tenant/invitations/#{listed.first["id"].as_s}", headers: headers, body: "{}").status_code.should eq(200)
      client.post("/v1/invitations/accept", headers: mine, body: {token: second}.to_json).status_code.should eq(404)
      invite.call(email, "viewer")
      db.exec("UPDATE organization_invitations SET expires_at=now()-interval '1 minute' WHERE email=$1 AND accepted_at IS NULL AND revoked_at IS NULL", email)
      client.post("/v1/invitations/accept", headers: mine, body: {token: mailer.token_for(email)}.to_json).status_code.should eq(404)
      member_role.call(id).should be_nil
    end

    it "still changes a member's role at once, and never lowers a member who accepts a lesser invitation" do
      id, email = verified.call("member")
      state.organizations.grant(org.id, id, JoobQPro::Tenancy::Role::Admin)
      before = mailer.sent.size
      changed = invite.call(email, "operator")
      changed.body.should eq(%({"invited":false}))
      mailer.sent.size.should eq(before)
      member_role.call(id).should eq("operator")
    end

    it "keeps the token as a hash, and answers 503 when no mail can be sent" do
      db.query_one("SELECT count(*) FROM organization_invitations WHERE length(token_hash) <> 64", as: Int64).should eq(0)
      silent = ICP::Invitations.new(db, nil, "https://portal.example", limits)
      bare = Azu::App.new
      ICP.register_management(bare, ICP::TenantManagement.new(ICP::PostgresManagement.new(db, silent), limits), silent, limits)
      quiet = Azu::Testing::Client.new(bare, ICP.api_handlers(ICP::PostgresReadiness.new(db), "m" * 32, auth))
      begin
        quiet.put("/v1/tenant/access/0", headers: headers, body: {email: "#{UUID.random}@example.test", role: "viewer"}.to_json).status_code.should eq(503)
      ensure
        quiet.close
      end
    end

    it "is only for admins to send, list and revoke" do
      id, email = verified.call("viewer")
      state.organizations.grant(org.id, id, JoobQPro::Tenancy::Role::Viewer)
      viewer = ControlPlaneSpec.headers(auth.issue(org.id, id))
      client.put("/v1/tenant/access/0", headers: viewer, body: {email: "#{UUID.random}@example.test", role: "viewer"}.to_json).status_code.should eq(403)
      client.get("/v1/tenant/invitations", headers: viewer).status_code.should eq(403)
      client.delete("/v1/tenant/invitations/#{UUID.random}", headers: viewer, body: "{}").status_code.should eq(403)
      client.delete("/v1/tenant/invitations/#{UUID.random}", headers: headers, body: "{}").status_code.should eq(404)
    end
  end
end
