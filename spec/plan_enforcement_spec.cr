require "spec"
require "../src/services/api"

# The plan a licence carries is what a self-hosted server enforces: Enterprise unlocks SSO and audit export, Pro and
# Community do not; a licence that expired, or that the portal has been unreachable for past the grace, falls back to
# Community instead of locking the server out; and the grace survives a restart.
module PlanEnforcementSpec
  alias L = JoobQUI::Licensing

  RSA    = OpenSSL::PKey::RSA.new(2048)
  KEYS   = {"plan" => RSA.public_key.to_pem}
  ISSUER = "https://issuer.example"
  SECRET = "d" * 64

  class Fixture
    getter org = UUID.random
    getter dep = UUID.random

    def claims(tier : String, max_users : Int32, sso : Bool, expires : Time = Time.utc + 30.days) : L::EntitlementClaims
      L::EntitlementClaims.new(iss: ISSUER, org: @org.to_s, cid: @dep.to_s, origin: "https://q.example", tier: tier,
        max_users: max_users, max_deployments: 1, sso_allowed: sso, iat: Time.utc.to_unix, exp: expires.to_unix)
    end

    def licence(tier : String, max_users : Int32, sso : Bool, expires : Time = Time.utc + 30.days) : String
      L::SmartToken.mint(claims(tier, max_users, sso, expires), SECRET, RSA.to_pem, "plan")
    end

    # A licence as one issued before features existed: a payload with no `features` key.
    def legacy_licence(tier : String, max_users : Int32, sso : Bool) : String
      payload = {"iss" => ISSUER, "org" => @org.to_s, "cid" => @dep.to_s, "origin" => "https://q.example", "tier" => tier,
                 "max_users" => max_users, "max_deployments" => 1, "sso_allowed" => sso, "iat" => Time.utc.to_unix, "exp" => (Time.utc + 30.days).to_unix}
      "#{L::SmartToken::PREFIX}#{JWT.encode(payload, RSA.to_pem, JWT::Algorithm::RS256, kid: "plan")}.#{SECRET}"
    end

    def settings(raw : String) : L::Settings
      L::Settings.from_store(JoobQUI::Bootstrap::Document.new({} of String => String, license: raw), public_keys: KEYS)
    end

    def verifier(raw : String, http : L::LicenseHTTP = Portal.new(raw), clock : -> Time::Instant = -> { Time.instant }) : L::DeploymentVerifier
      L::DeploymentVerifier.new(settings(raw), http: http, public_keys: KEYS, pro_public_keys: {} of String => Bytes, clock: clock)
    end

    def forget : Nil
      redis = JoobQ::RedisStore.instance.redis
      redis.del("#{L::DeploymentVerifier::REDIS_PREFIX}#{@dep}", "#{L::DeploymentVerifier::PRO_REDIS_PREFIX}#{@dep}", "#{L::DeploymentVerifier::CHECK_IN_REDIS_PREFIX}#{@dep}")
    end

    def stamp(at : Time) : Nil
      JoobQ::RedisStore.instance.redis.set("#{L::DeploymentVerifier::CHECK_IN_REDIS_PREFIX}#{@dep}", at.to_unix.to_s)
    end
  end

  # A portal stub: answers with the licence it was given, refuses with a status, or cannot be reached.
  class Portal < L::LicenseHTTP
    property licence : String
    property refuse : Int32? = nil
    property down = false

    def initialize(@licence : String)
    end

    def post(path : String, params : URI::Params) : JSON::Any
      JSON.parse("{}")
    end

    def post_json(path : String, body : String) : JSON::Any
      raise L::Failure.new(503, "license_service_unavailable") if down
      if status = refuse
        raise L::Failure.new(status, status == 403 ? "deployment_disabled" : "invalid_license_credentials")
      end
      JSON.parse({license_key: licence}.to_json)
    end
  end
end

alias PE = PlanEnforcementSpec

describe "What a licence's plan unlocks on the server" do
  it "unlocks SSO and audit export for Enterprise, and neither for Pro or Community" do
    fx = PE::Fixture.new
    fx.forget
    enterprise = fx.verifier(fx.licence("enterprise", 0, true))
    {enterprise.allows?("sso"), enterprise.allows?("audit_export"), enterprise.sso_allowed?}.should eq({true, true, true})

    pro = fx.verifier(fx.licence("pro", 0, false))
    {pro.allows?("sso"), pro.allows?("audit_export"), pro.tier, pro.max_users}.should eq({false, false, "pro", 0})

    community = fx.verifier(fx.licence("community", 3, false))
    {community.allows?("sso"), community.allows?("audit_export"), community.max_users}.should eq({false, false, 3})
    community.allows?("nothing_like_it").should be_false
  end

  it "keeps what a retired plan was sold with, from a licence that carries no features list" do
    fx = PE::Fixture.new
    fx.forget
    team = fx.verifier(fx.legacy_licence("team", 25, true))
    {team.allows?("sso"), team.allows?("audit_export"), team.features}.should eq({true, true, ["audit_export"]})
    starter = fx.verifier(fx.legacy_licence("starter", 5, false))
    {starter.allows?("sso"), starter.allows?("audit_export")}.should eq({false, true})
  end
end

describe "A licence that has lapsed" do
  it "falls back to Community, served and without the paid features" do
    fx = PE::Fixture.new
    fx.forget
    live = fx.licence("enterprise", 0, true)
    verifier = fx.verifier(live)
    verifier.serves?.should be_true
    verifier.lapsed_to_community?.should be_false
    verifier.apply_token!(JoobQUI::Licensing::SmartToken.parse(fx.licence("enterprise", 0, true, Time.utc - 1.day), PE::KEYS), "env")
    verifier.eligible?.should be_false
    {verifier.serves?, verifier.lapsed_to_community?, verifier.status}.should eq({true, true, "expired"})
    {verifier.tier, verifier.max_users, verifier.features}.should eq({"community", 3, [] of String})
    {verifier.allows?("sso"), verifier.allows?("audit_export")}.should eq({false, false})
  end

  it "is still refused when the portal disabled the deployment" do
    fx = PE::Fixture.new
    fx.forget
    raw = fx.licence("pro", 0, false)
    portal = PE::Portal.new(raw)
    portal.refuse = 403
    verifier = fx.verifier(raw, portal)
    expect_raises(JoobQUI::Licensing::Failure, "deployment_disabled") { verifier.heartbeat! }
    {verifier.serves?, verifier.lapsed_to_community?}.should eq({false, false})
  end
end

describe "The grace when the portal is unreachable" do
  it "survives a restart, so a server restarted during an outage keeps its plan" do
    fx = PE::Fixture.new
    fx.forget
    raw = fx.licence("enterprise", 0, true)
    portal = PE::Portal.new(raw)
    fx.verifier(raw, portal).heartbeat!

    portal.down = true
    restarted = fx.verifier(raw, portal)
    # Within the grace the held licence is kept and the failed check-in raises nothing.
    restarted.heartbeat!.eligible.should be_true
    {restarted.eligible?, restarted.tier, restarted.allows?("sso")}.should eq({true, "enterprise", true})
    (restarted.grace_until.not_nil! - Time.utc).should be > 6.days
  end

  it "ends seven days after the last check-in, and a stamp from the future earns nothing" do
    fx = PE::Fixture.new
    fx.forget
    raw = fx.licence("enterprise", 0, true)
    portal = PE::Portal.new(raw)
    portal.down = true

    fx.stamp(Time.utc - 8.days)
    late = fx.verifier(raw, portal)
    expect_raises(JoobQUI::Licensing::Failure) { late.heartbeat! }
    {late.eligible?, late.lapsed_to_community?, late.status, late.tier}.should eq({false, true, "unreachable", "community"})

    fx.stamp(Time.utc + 1.day)
    forged = fx.verifier(raw, portal)
    expect_raises(JoobQUI::Licensing::Failure) { forged.heartbeat! }
    {forged.eligible?, forged.tier}.should eq({false, "community"})

    # No stamp at all: a server that never reached the portal has no grace either.
    fx.forget
    never = fx.verifier(raw, portal)
    expect_raises(JoobQUI::Licensing::Failure) { never.heartbeat! }
    never.tier.should eq("community")
  end
end

describe "The API's entitlement check" do
  it "allows everything without a licence and refuses a feature the plan lacks, naming it" do
    JoobQUI::Api::Entitlements.check = nil
    JoobQUI::Api::Entitlements.allows?("audit_export").should be_true
    JoobQUI::Api::Entitlements.require!("audit_export")

    JoobQUI::Api::Entitlements.check = ->(feature : String) { feature != "audit_export" }
    begin
      error = expect_raises(JoobQUI::Api::PlanUpgradeRequired) { JoobQUI::Api::Entitlements.require!("audit_export") }
      {error.status_code, error.code}.should eq({402, "audit_export_upgrade_required"})
      JoobQUI::Api::Entitlements.require!("something_else")
    ensure
      JoobQUI::Api::Entitlements.check = nil
    end
  end

  it "names the same feature as the licence" do
    JoobQUI::Api::Entitlements::AUDIT_EXPORT.should eq(JoobQUI::Licensing::Feature::AUDIT_EXPORT)
  end

  it "puts the plan in force in GET /capabilities when the server has a licence, read at each request" do
    capabilities = JoobQUI::Api::Resources::Capabilities.new({"pro" => false} of String => Bool, {"api" => "1"}, JoobQUI::Api::SignUp::Closed)
    JoobQUI::Api::Entitlements.plan = nil
    capabilities.document.plan.should be_nil
    JSON.parse(capabilities.document.to_json).as_h.has_key?("plan").should be_false

    status = "active"
    JoobQUI::Api::Entitlements.plan = -> { JoobQUI::Api::Entitlements::Plan.new("pro", [] of String, false, 0, status, false) }
    begin
      JSON.parse(capabilities.document.to_json)["plan"]["status"].as_s.should eq("active")
      status = "expired"
      plan = JSON.parse(capabilities.document.to_json)["plan"]
      {plan["tier"].as_s, plan["status"].as_s, plan["sso"].as_bool, plan["lapsed"].as_bool}.should eq({"pro", "expired", false, false})
    ensure
      JoobQUI::Api::Entitlements.plan = nil
    end
  end
end
