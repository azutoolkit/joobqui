require "spec"
require "../../src/services/operations/grant"

alias OperationsGrant = JoobQUI::Operations

describe OperationsGrant::Grants do
  org = UUID.random
  env = UUID.random
  now = Time.utc
  key = "a" * 64

  it "authenticates a scoped command once and rejects replay" do
    grants = OperationsGrant::Grants.new(key)
    claims = OperationsGrant::Claims.new(org, env, "account:4", "operator", true, "POST", "/api/v1/queues/mail/pause", "{}", now)
    token = grants.sign(claims)
    grants.verify(token, org, env, claims.method, claims.target, "{}", now).role.should eq("operator")
    expect_raises(OperationsGrant::InvalidGrant) { grants.verify(token, org, env, claims.method, claims.target, "{}", now) }
  end

  it "binds the organization, environment, verb, full target and body" do
    grants = OperationsGrant::Grants.new(key)
    claims = OperationsGrant::Claims.new(org, env, "account:4", "admin", false, "POST", "/api/v1/workflows?limit=1", "{}", now)
    token = grants.sign(claims)
    [{UUID.random, env, claims.method, claims.target, "{}"},
     {org, UUID.random, claims.method, claims.target, "{}"},
     {org, env, "GET", claims.target, "{}"},
     {org, env, claims.method, "/api/v1/workflows?limit=2", "{}"},
     {org, env, claims.method, claims.target, "{\"other\":true}"}].each do |o, e, verb, target, body|
      expect_raises(OperationsGrant::InvalidGrant) { grants.verify(token, o, e, verb, target, body, now) }
    end
    grants.verify(token, org, env, claims.method, claims.target, "{}", now).subject.should eq("account:4")
  end

  it "refuses expired, future, tampered, malformed and incorrectly signed grants" do
    grants = OperationsGrant::Grants.new(key)
    [-31, 31].each do |seconds|
      claims = OperationsGrant::Claims.new(org, env, "account:4", "viewer", false, "GET", "/api/v1/queues", "", now + seconds.seconds)
      expect_raises(OperationsGrant::InvalidGrant) { grants.verify(grants.sign(claims), org, env, claims.method, claims.target, "", now) }
    end
    claims = OperationsGrant::Claims.new(org, env, "account:4", "viewer", false, "GET", "/api/v1/queues", "", now)
    ["", "bad.signature", grants.sign(claims) + "0", OperationsGrant::Grants.new("b" * 64).sign(claims)].each do |token|
      expect_raises(OperationsGrant::InvalidGrant) { grants.verify(token, org, env, claims.method, claims.target, "", now) }
    end
  end

  it "exposes operations while denying local identities, sign-in, and static UI" do
    %w[queues jobs dlq workers schedules workflows workflow-definitions workflow-attributes workflow-schedules workflow-scheduler workflow-retention workflow-builds workflow-archive alerts notification-channels telemetry export].each do |resource|
      OperationsGrant.allowed?("GET", "/api/v1/#{resource}").should be_true
    end
    %w[/ /ui/ /auth/login /api/v1/users /api/v1/tokens /api/v1/mfa /api/v1/accounts /api/v1/auth/oidc/start].each do |path|
      OperationsGrant.allowed?("GET", path).should be_false
      OperationsGrant.allowed?("POST", path).should be_false
    end
    OperationsGrant.allowed?("POST", "/api/v1/session").should be_false
    OperationsGrant.allowed?("DELETE", "/api/v1/session").should be_false
  end
end
