require "./access_support"

describe "audit hardening" do
  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    AccessSpec.reset
  end

  it "keeps strangers from growing the log without limit, but not signed-in callers" do
    cookie = {} of String => String
    30.times { |i| AccessSpec.send("POST", "/api/v1/session", {user: "guess#{i}", password: "nope-nope"}, cookie).status.should eq(401) }

    rows = AccessSpec.audit.events
    rows.count { |e| e.action == "session.sign_in" }.should eq(JoobQUI::Api::AuditThrottle::LIMIT)
    rows.count { |e| e.action == "audit.rate_limited" }.should eq(1)

    AccessSpec.login(JoobQUI::Api::Role::Operator)
    30.times { AccessSpec.send("POST", "/api/v1/queues/default/pause", nil, cookie).status.should eq(204) }
    AccessSpec.audit.events.count { |e| e.action == "POST /queues/default/pause" }.should eq(30)
  end

  it "does not record throttled (429) attempts" do
    cookie = {} of String => String
    statuses = 8.times.map { AccessSpec.send("POST", "/api/v1/session", {user: "one-name", password: "nope-nope"}, cookie).status }.to_a

    statuses.count(429).should be > 0
    AccessSpec.audit.events.count { |e| e.action == "session.sign_in" }.should eq(statuses.count(401))
  end

  it "takes a request id only if it is short and plain" do
    good = ApiSpec.get("/api/v1/capabilities", headers: {"X-Request-Id" => "abc-123.x_Y"})
    good.headers["X-Request-Id"].should eq("abc-123.x_Y")
    ["a b", "x" * 65, "ünï"].each do |bad|
      ApiSpec.get("/api/v1/capabilities", headers: {"X-Request-Id" => bad}).headers["X-Request-Id"].should match(/\A[0-9a-f]{8}-[0-9a-f]{4}-/)
    end
  end

  it "defuses a formula in every CSV cell" do
    event = JoobQUI::Api::AuditEvent.new(1_i64, 0_i64, "=a", "+b", "-c", "@d", "=e", "=f", "=g", "@h")
    row = CSV.parse(JoobQUI::Api::AuditCsv.render([event]))[1]
    row[2..].each { |cell| cell.should start_with("'") }
  end

  it "strips control characters from what is recorded, and marks unauthenticated actors" do
    cookie = {} of String => String
    AccessSpec.send("POST", "/api/v1/session", {user: "ada\u0000\nforged: admin\u202E", password: "nope-nope"}, cookie)

    event = AccessSpec.audit.events.last
    event.actor.should eq("attempt:adaforged: admin")
    event.target.should eq("adaforged: admin")
  end

  it "refuses times that are out of range" do
    headers = AccessSpec.login(JoobQUI::Api::Role::Admin)
    AccessSpec.get("/api/v1/audit?from=99999999999999999", headers).status.should eq(422)
    AccessSpec.get("/api/v1/audit?to=-5", headers).status.should eq(422)
  end

  describe "fail closed" do
    it "refuses to create or revoke a token, or to demote or deactivate an account, when the intent cannot be recorded" do
      headers = AccessSpec.login(JoobQUI::Api::Role::Admin)
      AccessSpec.directory.add("root@example.com", JoobQUI::Api::Role::Admin)
      second = AccessSpec.directory.add("second@example.com", JoobQUI::Api::Role::Admin)
      made = AccessSpec.send("POST", "/api/v1/tokens", {name: "keep", role: "viewer"}, headers)
      AccessSpec.audit.fail = true

      AccessSpec.send("POST", "/api/v1/tokens", {name: "new", role: "viewer"}, headers).status.should eq(503)
      AccessSpec.tokens.tokens.map(&.name).should eq(["keep"])
      AccessSpec.send("DELETE", "/api/v1/tokens/#{made["token"]["id"]}", nil, headers).status.should eq(503)
      AccessSpec.tokens.get(made["token"]["id"].as_i64).not_nil!.status.should eq("active")
      AccessSpec.send("PUT", "/api/v1/users/#{second.id}", {role: "viewer"}, headers).status.should eq(503)
      AccessSpec.send("PUT", "/api/v1/users/#{second.id}", {active: false}, headers).status.should eq(503)
      AccessSpec.directory.find(second.id).not_nil!.role.should eq("admin")

      # promoting and re-activating are not critical: they go ahead, and are logged loudly if unrecorded
      AccessSpec.send("PUT", "/api/v1/users/#{second.id}", {active: true}, headers).status.should eq(200)
    end
  end

  describe "tokens" do
    it "has names that are plain, unique without regard to case, and unlike an environment token's" do
      headers = AccessSpec.login(JoobQUI::Api::Role::Admin)
      AccessSpec.send("POST", "/api/v1/tokens", {name: "Deploy bot", role: "viewer"}, headers).status.should eq(201)

      AccessSpec.send("POST", "/api/v1/tokens", {name: "deploy BOT", role: "viewer"}, headers).status.should eq(409)
      ["bad\nname", "semi;colon", "x" * 65, "0123abcd", "<b>"].each do |name|
        AccessSpec.send("POST", "/api/v1/tokens", {name: name, role: "viewer"}, headers).status.should eq(422)
      end
    end

    it "does not ask the store about what is not shaped like a token, and remembers a miss for a few seconds" do
      ApiSpec.browser.user = nil
      AccessSpec.get("/api/v1/session", {"Authorization" => "Bearer garbage"}).status.should eq(401)
      AccessSpec.tokens.lookups.should eq(0)

      guess = {"Authorization" => "Bearer jq_#{"c" * 64}"}
      3.times { AccessSpec.get("/api/v1/session", guess).status.should eq(401) }
      AccessSpec.tokens.lookups.should eq(1)
    end

    it "gives a live socket a principal that goes dead when the token is revoked, expires or changes role" do
      headers = AccessSpec.login(JoobQUI::Api::Role::Admin)
      secrets = %w[one two three].map { |name| AccessSpec.send("POST", "/api/v1/tokens", {name: name, role: "operator"}, headers) }
      authenticator = JoobQUI::Api::StoredTokens.new(AccessSpec.tokens)
      principal = ->(reply : ApiSpec::Reply) do
        request = HTTP::Request.new("GET", "/")
        request.headers["Authorization"] = "Bearer #{reply["secret"].as_s}"
        authenticator.authenticate(HTTP::Server::Context.new(request, HTTP::Server::Response.new(IO::Memory.new))).not_nil!
      end
      alive = secrets.map { |reply| principal.call(reply) }
      alive.each(&.alive?.should(be_true))
      writes = AccessSpec.tokens.writes

      AccessSpec.send("DELETE", "/api/v1/tokens/#{secrets[0]["token"]["id"]}", nil, headers)
      AccessSpec.tokens.replace(secrets[1]["token"]["id"].as_i64, expires_at: Time.utc.to_unix_ms - 1000)
      AccessSpec.tokens.replace(secrets[2]["token"]["id"].as_i64, role: "admin")

      alive.map(&.alive?).should eq([false, false, false])
      AccessSpec.tokens.writes.should eq(writes) # asking does not note a use
    end
  end

  describe "users" do
    it "answers 404 for an account that vanished, and says which tokens went with a demotion" do
      headers = AccessSpec.login(JoobQUI::Api::Role::Admin)
      AccessSpec.directory.add("root@example.com", JoobQUI::Api::Role::Admin)
      olga = AccessSpec.directory.add("olga@example.com", JoobQUI::Api::Role::Operator)
      AccessSpec.directory.tokens[olga.id] = 2

      AccessSpec.send("PUT", "/api/v1/users/#{olga.id}", {role: "viewer"}, headers).status.should eq(200)

      AccessSpec.audit.events.last.detail.should eq("operator -> viewer; 2 tokens revoked")
      AccessSpec.send("PUT", "/api/v1/users/999", {role: "viewer"}, headers).status.should eq(404)
    end
  end
end
