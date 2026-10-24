require "./support"

describe JoobQUI::Api::Role do
  it "orders viewer, operator and admin, and reads names in any case" do
    admin, operator, viewer = JoobQUI::Api::Role::Admin, JoobQUI::Api::Role::Operator, JoobQUI::Api::Role::Viewer

    admin.at_least?(operator).should be_true
    operator.at_least?(operator).should be_true
    viewer.at_least?(operator).should be_false
    JoobQUI::Api::Role.from_wire?(" Operator ").should eq(operator)
    JoobQUI::Api::Role.from_wire?("root").should be_nil
    JoobQUI::Api::Role.from_wire?(nil).should be_nil
    admin.wire.should eq("admin")
  end
end

describe JoobQUI::Api::BearerTokens do
  it "gives tokens the operator role unless the entry names one, and an unknown name the least" do
    hash = ->(token : String) { JoobQUI::Api::BearerTokens.hash(token) }
    tokens = JoobQUI::Api::BearerTokens.parse("#{hash.call("aaa")}, #{hash.call("bbb")}:admin ,#{hash.call("ccc")}:viewer,#{hash.call("ddd")}:root")
    role_of = ->(token : String) do
      request = HTTP::Request.new("GET", "/")
      request.headers["Authorization"] = "Bearer #{token}"
      tokens.authenticate(HTTP::Server::Context.new(request, HTTP::Server::Response.new(IO::Memory.new))).try(&.role)
    end

    role_of.call("aaa").should eq(JoobQUI::Api::Role::Operator)
    role_of.call("bbb").should eq(JoobQUI::Api::Role::Admin)
    role_of.call("ccc").should eq(JoobQUI::Api::Role::Viewer)
    role_of.call("ddd").should eq(JoobQUI::Api::Role::Viewer)
    role_of.call("zzz").should be_nil
  end
end

describe "roles on the API" do
  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    ApiSpec.reset
  end

  cookie = {} of String => String

  it "lets a viewer read and sign out, and refuses every change with forbidden_role" do
    ApiSpec.browser.user = "vera@example.com"
    ApiSpec.browser.role = JoobQUI::Api::Role::Viewer

    ApiSpec.get("/api/v1/queues", headers: cookie).status.should eq(200)
    ApiSpec.get("/api/v1/dlq", headers: cookie).status.should eq(200)
    me = ApiSpec.get("/api/v1/session", headers: cookie)
    me["role"].as_s.should eq("viewer")

    refused = ApiSpec.post("/api/v1/queues/default/pause", headers: cookie)
    refused.status.should eq(403)
    refused["error"]["code"].as_s.should eq("forbidden_role")
    ApiSpec.store.paused?("default").should be_false
    ApiSpec.post("/api/v1/dlq/purge", {jids: ["x"]}, headers: cookie).status.should eq(403)
    ApiSpec.post("/api/v1/workflows", {name: "smoke-test"}, headers: cookie).status.should eq(403)

    ApiSpec.call("DELETE", "/api/v1/session", headers: cookie).status.should eq(204)
  end

  it "lets an operator change queues, and reports the role" do
    ApiSpec.browser.user = "olga@example.com"
    ApiSpec.browser.role = JoobQUI::Api::Role::Operator

    ApiSpec.post("/api/v1/queues/default/pause", headers: cookie).status.should eq(204)
    ApiSpec.get("/api/v1/session", headers: cookie)["role"].as_s.should eq("operator")
  end

  it "treats a bearer token as an operator, as it always was" do
    ApiSpec.post("/api/v1/queues/default/pause", csrf: false).status.should eq(204)
    ApiSpec.get("/api/v1/session")["role"].as_s.should eq("operator")
  end

  it "says which role signed in" do
    reply = ApiSpec.post("/api/v1/session", {user: "ada", password: "lovelace"}, headers: cookie)

    reply["role"].as_s.should eq("operator")
  end

  it "makes an account made by open sign-up a viewer, and one made by an invite what the invite carried" do
    ApiSpec.post("/api/v1/accounts", {email: "new1@example.com", username: "new1", password: "Passw0rd!new1"}, headers: cookie)
    ApiSpec.credentials.signed_up_roles.last.should eq(JoobQUI::Api::Role::Viewer)

    code = JoobQUI::Api::Invites.new(ApiSpec.store.redis).create(role: JoobQUI::Api::Role::Admin)
    invite_server = ApiSpec.build_server(JoobQUI::Api::SignUp::Invite)
    reply = ApiSpec.post("/api/v1/accounts", {email: "new2@example.com", username: "new2", password: "Passw0rd!new2", invite: code}, headers: cookie, on: invite_server)

    reply.status.should eq(201)
    ApiSpec.credentials.signed_up_roles.last.should eq(JoobQUI::Api::Role::Admin)
  end

  it "keeps an invite's role when it is given back after a refused sign-up" do
    code = JoobQUI::Api::Invites.new(ApiSpec.store.redis).create(role: JoobQUI::Api::Role::Operator)
    invite_server = ApiSpec.build_server(JoobQUI::Api::SignUp::Invite)

    ApiSpec.post("/api/v1/accounts", {email: "ada@example.com", username: "ada", password: "Passw0rd!ada", invite: code}, headers: cookie, on: invite_server).status.should eq(422)

    JoobQUI::Api::Invites.new(ApiSpec.store.redis).claim(code).not_nil!.role.should eq(JoobQUI::Api::Role::Operator)
  end
end
