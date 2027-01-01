require "./access_support"

describe "tokens that make tokens, and environment tokens" do
  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    AccessSpec.reset
  end

  after_each { ENV.delete("JOOBQUI_ALLOW_ENV_TOKEN_ADMIN") }

  it "gives a token the owner of the session that made it, and a stored token cannot make tokens or manage accounts" do
    AccessSpec.account_id = 7_i64
    headers = AccessSpec.login(JoobQUI::Api::Role::Admin)
    first = AccessSpec.send("POST", "/api/v1/tokens", {name: "root-token", role: "admin"}, headers)
    first.status.should eq(201)
    AccessSpec.send("POST", "/api/v1/tokens", {name: "second", role: "operator"}, headers).status.should eq(201)
    AccessSpec.tokens.creators.values.should eq([7_i64, 7_i64])

    # An admin token never passed a second factor: it reads, but it does not mint tokens, change accounts or channels.
    ApiSpec.browser.user = nil
    bearer = {"Authorization" => "Bearer #{first["secret"].as_s}"}
    AccessSpec.get("/api/v1/tokens", bearer).status.should eq(200)
    [{"POST", "/api/v1/tokens", {name: "child", role: "viewer"}}, {"DELETE", "/api/v1/tokens/1", nil}, {"PUT", "/api/v1/users/1", {role: "viewer"}},
     {"POST", "/api/v1/notification-channels", {name: "x", kind: "email", email: "a@example.com"}}, {"PUT", "/api/v1/notification-channels/1", {enabled: false}},
     {"DELETE", "/api/v1/notification-channels/1", nil}].each do |verb, path, body|
      reply = AccessSpec.send(verb, path, body, bearer)
      {verb, path, reply.status, reply["error"]["code"].as_s}.should eq({verb, path, 403, "session_required"})
    end
    AccessSpec.tokens.tokens.size.should eq(2)
  end

  it "refuses environment tokens that create tokens or change users, unless an admin one is allowed to" do
    AccessSpec.directory.add("vera@example.com")
    env_admin = {"Authorization" => "Bearer #{AccessSpec::ENV_ADMIN}"}
    ApiSpec.browser.user = nil

    refused = AccessSpec.send("POST", "/api/v1/tokens", {name: "orphan", role: "viewer"}, env_admin)
    refused.status.should eq(403)
    refused["error"]["code"].as_s.should eq("env_token_admin")
    AccessSpec.send("PUT", "/api/v1/users/1", {role: "admin"}, env_admin)["error"]["code"].as_s.should eq("env_token_admin")
    AccessSpec.tokens.tokens.should be_empty

    ENV["JOOBQUI_ALLOW_ENV_TOKEN_ADMIN"] = "true"
    AccessSpec.send("POST", "/api/v1/tokens", {name: "allowed", role: "viewer"}, env_admin).status.should eq(201)
    AccessSpec.tokens.creators.values.should eq([nil])
    AccessSpec.send("PUT", "/api/v1/users/1", {role: "operator"}, env_admin).status.should eq(200)
  end

  it "does not look a client's bearer guesses up any more once it has made too many" do
    ApiSpec.browser.user = nil
    60.times { |i| AccessSpec.get("/api/v1/session", {"Authorization" => "Bearer jq_#{i.to_s(16).rjust(64, '0')}"}).status.should eq(401) }

    AccessSpec.tokens.lookups.should eq(30)
  end
end

describe "text that is recorded" do
  it "survives invalid UTF-8 and drops invisible characters" do
    JoobQUI::Api.clean("a\xffb", 10).should eq("a�b")
    JoobQUI::Api.clean("a b c؜d​e‌f‍g⁠h﻿i\u0000j", 30).should eq("abcdefghij")
    JoobQUI::Api.clean("x" * 50, 5).should eq("xxxxx")
  end

  it "counts an IPv6 client by its /64 and an IPv4 client by its address" do
    JoobQUI::Api.client_network("203.0.113.9").should eq("203.0.113.9")
    JoobQUI::Api.client_network("2001:db8:1:2:aaaa:bbbb:cccc:dddd").should eq("2001:db8:1:2::/64")
    JoobQUI::Api.client_network("2001:db8:1:2::1").should eq("2001:db8:1:2::/64")
    JoobQUI::Api.client_network("2001:DB8:1:2:0:0:0:9").should eq("2001:db8:1:2::/64")
    JoobQUI::Api.client_network("::1").should eq("0:0:0:0::/64")
    JoobQUI::Api.client_network("unknown").should eq("unknown")
  end

  it "refuses a sign-in whose name is not valid UTF-8 before it looks at the password, like a body that is not JSON" do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    AccessSpec.reset
    body = String.new(Bytes[123, 34, 117, 115, 101, 114, 34, 58, 34, 97, 0xff, 98, 34, 44, 34, 112, 97, 115, 115, 119, 111, 114, 100, 34, 58, 34, 120, 120, 120, 120, 34, 125]) # {"user":"a\xffb","password":"xxxx"}

    {body => 400, %({"user":) => 422}.each do |unreadable, status|
      reply = ApiSpec.call("POST", "/api/v1/session", unreadable, headers: {} of String => String, on: AccessSpec.api)
      reply.status.should eq(status)
      reply.headers["Set-Cookie"]?.should be_nil
    end
    AccessSpec.audit.events.should be_empty # no sign-in was tried: there is no name to record
  end
end
