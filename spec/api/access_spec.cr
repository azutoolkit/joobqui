require "./support"

# The audit log, managed tokens and user management, against in-memory stores (the database-backed ones have their own spec).
module AccessSpec
  include JoobQUI::Api

  class_getter audit = MemoryAuditLog.new
  class_getter tokens = MemoryTokenStore.new
  class_getter directory = MemoryDirectory.new

  def self.server : Server
    authenticator = Authenticators.new([
      BearerTokens.new([BearerTokens.hash(ApiSpec::TOKEN)]),
      StoredTokens.new(tokens),
      SessionCookie.new(-> { ApiSpec.browser.user.try { |name| Principal.new(name, cookie: true, role: ApiSpec.browser.role) } }),
    ] of Authenticator)
    Server.new(authenticator, {"joobqui" => "spec"}, ApiSpec.credentials, StaticQueues.new({"default" => 4}), ApiSpec.store,
      sign_up: SignUp::Open, audit: audit, tokens: tokens, directory: directory)
  end

  class_getter api : Server { server }

  def self.reset : Nil
    ApiSpec.reset
    @@audit = MemoryAuditLog.new
    @@tokens = MemoryTokenStore.new
    @@directory = MemoryDirectory.new
    @@api = server
  end

  def self.login(role : Role) : Hash(String, String)
    ApiSpec.browser.user = "#{role.wire}@example.com"
    ApiSpec.browser.role = role
    {} of String => String
  end

  def self.get(path : String, headers = {} of String => String) : ApiSpec::Reply
    ApiSpec.get(path, headers: headers, on: api)
  end

  def self.send(method : String, path : String, body = nil, headers = {} of String => String) : ApiSpec::Reply
    ApiSpec.call(method, path, body.try(&.to_json), headers: headers, on: api)
  end
end

describe "the audit log, tokens and users on the API" do
  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    AccessSpec.reset
  end

  describe "who may use it" do
    it "refuses viewers and operators on every admin route, and records the refusal" do
      routes = [{"GET", "/api/v1/audit"}, {"GET", "/api/v1/audit?format=csv"}, {"GET", "/api/v1/users"}, {"PUT", "/api/v1/users/1"},
                {"GET", "/api/v1/tokens"}, {"POST", "/api/v1/tokens"}, {"DELETE", "/api/v1/tokens/1"}]

      [JoobQUI::Api::Role::Viewer, JoobQUI::Api::Role::Operator].each do |role|
        headers = AccessSpec.login(role)
        routes.each do |method, path|
          reply = AccessSpec.send(method, path, nil, headers)
          reply.status.should eq(403)
          reply["error"]["code"].as_s.should eq("forbidden_role")
        end
      end

      AccessSpec.audit.events.map(&.outcome).uniq!.should eq(["denied"])
      AccessSpec.audit.events.size.should eq(6) # the three that change state, for each of the two roles; reads are not recorded
    end

    it "refuses callers who are not signed in, without recording them" do
      AccessSpec.send("GET", "/api/v1/audit", nil, {} of String => String).status.should eq(401)
      AccessSpec.send("POST", "/api/v1/tokens", {name: "x", role: "viewer"}, {} of String => String).status.should eq(401)
      AccessSpec.audit.events.should be_empty
    end

    it "lets an admin in" do
      headers = AccessSpec.login(JoobQUI::Api::Role::Admin)
      AccessSpec.get("/api/v1/audit", headers).status.should eq(200)
      AccessSpec.get("/api/v1/users", headers).status.should eq(200)
      AccessSpec.get("/api/v1/tokens", headers).status.should eq(200)
    end
  end

  describe "recording" do
    it "records a state-changing call with who, what and the outcome, and nothing from the body or the credentials" do
      reply = AccessSpec.send("POST", "/api/v1/dlq/purge", {jids: ["secret-jid-123"]}, ApiSpec::HEADER)
      reply.status.should eq(200)

      event = AccessSpec.audit.events.last
      event.action.should eq("POST /dlq/purge")
      event.actor.should start_with("token:")
      event.role.should eq("operator")
      event.outcome.should eq("success")
      event.client.should_not be_empty
      event.request_id.should eq(reply.headers["X-Request-Id"])
      AccessSpec.audit.events.to_json.should_not contain("secret-jid-123")
      AccessSpec.audit.events.to_json.should_not contain(ApiSpec::TOKEN)
    end

    it "records a failed call as a failure, and does not record reads" do
      AccessSpec.send("POST", "/api/v1/queues/nope/pause", nil, ApiSpec::HEADER).status.should eq(404)
      AccessSpec.get("/api/v1/queues", ApiSpec::HEADER).status.should eq(200)

      AccessSpec.audit.events.size.should eq(1)
      AccessSpec.audit.events.first.outcome.should eq("failure")
    end

    it "records sign-in, a failed sign-in, sign-out and sign-up, without the password" do
      cookie = {} of String => String
      AccessSpec.send("POST", "/api/v1/session", {user: "Ada", password: "lovelace"}, cookie).status.should eq(200)
      AccessSpec.send("POST", "/api/v1/session", {user: "Ada", password: "wrong-password-xyz"}, cookie).status.should eq(401)
      AccessSpec.login(JoobQUI::Api::Role::Operator)
      AccessSpec.send("DELETE", "/api/v1/session", nil, cookie).status.should eq(204)
      AccessSpec.send("POST", "/api/v1/accounts", {email: "New@Example.com", username: "newbie", password: "Passw0rd!secret"}, cookie).status.should eq(201)

      rows = AccessSpec.audit.events.map { |e| {e.action, e.actor, e.outcome} }
      rows.should eq([
        {"session.sign_in", "ada@example.com", "success"},
        {"session.sign_in", "ada", "failure"},
        {"session.sign_out", "operator@example.com", "success"},
        {"account.sign_up", "new@example.com", "success"},
      ])
      AccessSpec.audit.events.first.role.should eq("operator")
      AccessSpec.audit.events.to_json.should_not contain("lovelace")
      AccessSpec.audit.events.to_json.should_not contain("wrong-password-xyz")
      AccessSpec.audit.events.to_json.should_not contain("Passw0rd!secret")
    end

    it "carries on when the audit log cannot be written" do
      AccessSpec.audit.fail = true

      AccessSpec.send("POST", "/api/v1/queues/default/pause", nil, ApiSpec::HEADER).status.should eq(204)
      AccessSpec.audit.events.should be_empty
    end

    it "removes events older than the retention, and says so" do
      old = (Time.utc - 400.days).to_unix_ms
      AccessSpec.audit.write(JoobQUI::Api::AuditEvent.new(0_i64, old, "a", "admin", "x", "old.thing", "", nil, "success", "r"))
      AccessSpec.audit.record("b", "admin", "x", "new.thing")

      AccessSpec.api.purge_audit(365.days).should eq(1)

      AccessSpec.audit.events.map(&.action).should eq(["new.thing", "audit.purge"])
    end
  end

  describe "reading the log" do
    it "filters by actor, action, outcome and time, and pages" do
      headers = AccessSpec.login(JoobQUI::Api::Role::Admin)
      now = Time.utc.to_unix_ms
      AccessSpec.audit.write(JoobQUI::Api::AuditEvent.new(0_i64, now - 10 * 86_400_000, "ann@example.com", "operator", "1.1.1.1", "queue.pause", "default", nil, "success", "r1"))
      AccessSpec.audit.write(JoobQUI::Api::AuditEvent.new(0_i64, now, "bob@example.com", "viewer", "2.2.2.2", "session.sign_in", "bob", nil, "failure", "r2"))
      AccessSpec.audit.write(JoobQUI::Api::AuditEvent.new(0_i64, now, "ann@example.com", "operator", "1.1.1.1", "session.sign_in", "ann", nil, "success", "r3"))

      names = ->(query : String) { AccessSpec.get("/api/v1/audit?#{query}", headers)["items"].as_a.map(&.["request_id"].as_s) }
      names.call("").should eq(%w[r3 r2 r1])
      names.call("actor=ANN").should eq(%w[r3 r1])
      names.call("action=sign_in").should eq(%w[r3 r2])
      names.call("outcome=failure").should eq(%w[r2])
      names.call("from=#{Time.utc.to_s("%F")}").should eq(%w[r3 r2])
      names.call("to=#{(Time.utc - 5.days).to_s("%F")}").should eq(%w[r1])
      names.call("from=#{now - 1000}").should eq(%w[r3 r2])

      first = AccessSpec.get("/api/v1/audit?limit=2", headers)
      first["items"].as_a.size.should eq(2)
      next_page = AccessSpec.get("/api/v1/audit?limit=2&cursor=#{first["next_cursor"].as_s}", headers)
      next_page["items"].as_a.map(&.["request_id"].as_s).should eq(%w[r1])
      next_page["next_cursor"].raw.should be_nil
    end

    it "refuses a filter it cannot read" do
      headers = AccessSpec.login(JoobQUI::Api::Role::Admin)
      AccessSpec.get("/api/v1/audit?outcome=maybe", headers).status.should eq(422)
      AccessSpec.get("/api/v1/audit?from=yesterday", headers).status.should eq(422)
      AccessSpec.get("/api/v1/audit?format=xml", headers).status.should eq(422)
    end

    it "exports the selection as JSON and CSV files, and records the export" do
      headers = AccessSpec.login(JoobQUI::Api::Role::Admin)
      AccessSpec.audit.record("=cmd|' /C calc'!A0", "admin", "1.1.1.1", "x.y", "t,with \"quotes\"")

      json = AccessSpec.get("/api/v1/audit?format=json&actor=cmd", headers)
      json.status.should eq(200)
      json.headers["Content-Disposition"].should contain("attachment")
      json["items"].as_a.size.should eq(1)

      csv = AccessSpec.get("/api/v1/audit?format=csv", headers)
      csv.headers["Content-Type"].should start_with("text/csv")
      csv.headers["Content-Disposition"].should contain(".csv")
      lines = CSV.parse(csv.body)
      lines.first.should eq(JoobQUI::Api::AuditCsv::HEADER)
      row = lines.find! { |line| line[5] == "x.y" }
      row[2].should start_with("'=cmd") # not a formula in a spreadsheet
      row[6].should eq("t,with \"quotes\"")

      AccessSpec.audit.events.select { |e| e.action == "audit.export" }.map(&.target).should eq(["json", "csv"])
    end
  end

  describe "tokens" do
    it "shows the token once, works as the role it was given, and is never listed" do
      headers = AccessSpec.login(JoobQUI::Api::Role::Admin)
      created = AccessSpec.send("POST", "/api/v1/tokens", {name: "ci", role: "viewer", expires_in_days: 30}, headers)
      created.status.should eq(201)
      secret = created["secret"].as_s
      secret.should start_with("jq_")
      created["token"]["status"].as_s.should eq("active")
      created["token"]["created_by"].as_s.should eq("admin@example.com")

      listed = AccessSpec.get("/api/v1/tokens", headers)
      listed.body.should_not contain(secret)
      listed["items"].as_a.map(&.["name"].as_s).should eq(["ci"])

      ApiSpec.browser.user = nil
      bearer = {"Authorization" => "Bearer #{secret}"}
      AccessSpec.get("/api/v1/session", bearer)["role"].as_s.should eq("viewer")
      AccessSpec.send("POST", "/api/v1/queues/default/pause", nil, bearer).status.should eq(403)

      event = AccessSpec.audit.events.find! { |e| e.action == "token.create" }
      event.target.should eq("ci")
      AccessSpec.audit.events.to_json.should_not contain(secret)
    end

    it "stops working when revoked or expired, and the environment tokens keep working" do
      headers = AccessSpec.login(JoobQUI::Api::Role::Admin)
      a = AccessSpec.send("POST", "/api/v1/tokens", {name: "a", role: "operator"}, headers)
      b = AccessSpec.send("POST", "/api/v1/tokens", {name: "b", role: "operator", expires_in_days: 1}, headers)
      ApiSpec.browser.user = nil
      use = ->(reply : ApiSpec::Reply) { AccessSpec.get("/api/v1/queues", {"Authorization" => "Bearer #{reply["secret"].as_s}"}).status }
      use.call(a).should eq(200)
      use.call(b).should eq(200)

      AccessSpec.tokens.replace(b["token"]["id"].as_i64, expires_at: Time.utc.to_unix_ms - 1000)
      use.call(b).should eq(401)

      AccessSpec.login(JoobQUI::Api::Role::Admin)
      revoked = AccessSpec.send("DELETE", "/api/v1/tokens/#{a["token"]["id"]}", nil, {} of String => String)
      revoked.status.should eq(200)
      revoked["status"].as_s.should eq("revoked")
      ApiSpec.browser.user = nil
      use.call(a).should eq(401)

      AccessSpec.get("/api/v1/queues", ApiSpec::HEADER).status.should eq(200)
      AccessSpec.audit.events.map(&.action).should contain("token.revoke")
    end

    it "notes when a token was used at most once a minute" do
      headers = AccessSpec.login(JoobQUI::Api::Role::Admin)
      created = AccessSpec.send("POST", "/api/v1/tokens", {name: "busy", role: "viewer"}, headers)
      ApiSpec.browser.user = nil
      bearer = {"Authorization" => "Bearer #{created["secret"].as_s}"}

      3.times { AccessSpec.get("/api/v1/queues", bearer).status.should eq(200) }
      AccessSpec.tokens.writes.should eq(1)

      AccessSpec.tokens.replace(created["token"]["id"].as_i64, last_used_at: Time.utc.to_unix_ms - 61_000)
      AccessSpec.get("/api/v1/queues", bearer)
      AccessSpec.tokens.writes.should eq(2)
    end

    it "refuses bad input and unknown tokens" do
      headers = AccessSpec.login(JoobQUI::Api::Role::Admin)
      AccessSpec.send("POST", "/api/v1/tokens", {name: "", role: "viewer"}, headers).status.should eq(422)
      AccessSpec.send("POST", "/api/v1/tokens", {name: "x", role: "root"}, headers).status.should eq(422)
      AccessSpec.send("POST", "/api/v1/tokens", {name: "x", role: "viewer", expires_in_days: 0}, headers).status.should eq(422)
      AccessSpec.send("DELETE", "/api/v1/tokens/999", nil, headers).status.should eq(404)
      ApiSpec.browser.user = nil
      AccessSpec.get("/api/v1/session", {"Authorization" => "Bearer jq_made_up"}).status.should eq(401)
    end

    it "treats a token store that is down as no token, not a crash" do
      AccessSpec.tokens.fail = true
      ApiSpec.browser.user = nil

      AccessSpec.get("/api/v1/session", {"Authorization" => "Bearer jq_anything"}).status.should eq(401)
      AccessSpec.get("/api/v1/queues", ApiSpec::HEADER).status.should eq(200)
    end
  end

  describe "users" do
    it "lists accounts and changes a role, ending the sessions, and audits it" do
      headers = AccessSpec.login(JoobQUI::Api::Role::Admin)
      AccessSpec.directory.add("root@example.com", JoobQUI::Api::Role::Admin)
      vera = AccessSpec.directory.add("vera@example.com")

      AccessSpec.get("/api/v1/users", headers)["items"].as_a.map(&.["email"].as_s).should eq(%w[root@example.com vera@example.com])

      reply = AccessSpec.send("PUT", "/api/v1/users/#{vera.id}", {role: "operator"}, headers)
      reply.status.should eq(200)
      reply["role"].as_s.should eq("operator")
      AccessSpec.directory.ended.should eq([vera.id])

      event = AccessSpec.audit.events.last
      {event.action, event.target, event.detail, event.actor}.should eq({"user.role", "vera@example.com", "viewer -> operator", "admin@example.com"})
    end

    it "deactivates and reactivates an account" do
      headers = AccessSpec.login(JoobQUI::Api::Role::Admin)
      AccessSpec.directory.add("root@example.com", JoobQUI::Api::Role::Admin)
      vera = AccessSpec.directory.add("vera@example.com")

      AccessSpec.send("PUT", "/api/v1/users/#{vera.id}", {active: false}, headers)["active"].as_bool.should be_false
      AccessSpec.send("PUT", "/api/v1/users/#{vera.id}", {active: true}, headers)["active"].as_bool.should be_true

      AccessSpec.audit.events.map(&.action).should eq(%w[user.deactivate user.activate])
    end

    it "refuses to demote or deactivate the last active admin, and allows it once there is another" do
      headers = AccessSpec.login(JoobQUI::Api::Role::Admin)
      root = AccessSpec.directory.add("root@example.com", JoobQUI::Api::Role::Admin)
      AccessSpec.directory.add("gone@example.com", JoobQUI::Api::Role::Admin, active: false) # an inactive admin is not one to rely on

      demote = AccessSpec.send("PUT", "/api/v1/users/#{root.id}", {role: "viewer"}, headers)
      demote.status.should eq(409)
      demote["error"]["message"].as_s.should contain("last active admin")
      AccessSpec.send("PUT", "/api/v1/users/#{root.id}", {active: false}, headers).status.should eq(409)
      AccessSpec.directory.find(root.id).not_nil!.role.should eq("admin")
      AccessSpec.audit.events.map(&.outcome).uniq!.should eq(["failure"])

      second = AccessSpec.directory.add("second@example.com", JoobQUI::Api::Role::Admin)
      AccessSpec.send("PUT", "/api/v1/users/#{root.id}", {role: "viewer"}, headers).status.should eq(200)
      AccessSpec.send("PUT", "/api/v1/users/#{second.id}", {active: false}, headers).status.should eq(409)
    end

    it "refuses unclear changes and unknown accounts" do
      headers = AccessSpec.login(JoobQUI::Api::Role::Admin)
      vera = AccessSpec.directory.add("vera@example.com")

      AccessSpec.send("PUT", "/api/v1/users/#{vera.id}", {role: "root"}, headers).status.should eq(422)
      AccessSpec.send("PUT", "/api/v1/users/#{vera.id}", {role: "admin", active: false}, headers).status.should eq(422)
      AccessSpec.send("PUT", "/api/v1/users/#{vera.id}", {} of String => String, headers).status.should eq(422)
      AccessSpec.send("PUT", "/api/v1/users/#{vera.id}", {active: "no"}, headers).status.should eq(422)
      AccessSpec.send("PUT", "/api/v1/users/999", {role: "viewer"}, headers).status.should eq(404)
    end
  end
end
