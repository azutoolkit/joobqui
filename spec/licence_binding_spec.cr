require "spec"
require "../src/services/api"

# A self-hosted server keeps only its own licence: a genuine licence of another deployment (one key pair signs every
# customer's) or an older one of its own, put in Redis or sent back by a check-in, is not adopted; Redis never holds
# the deployment secret; the offline grace cannot be stretched by setting the clock back; and a refused check-in
# takes the delivered Pro key away at once.
module LicenceBindingSpec
  alias L = JoobQUI::Licensing

  RSA     = OpenSSL::PKey::RSA.new(2048)
  KEYS    = {"bind" => RSA.public_key.to_pem}
  ISSUER  = "https://issuer.example"
  SECRET  = "c" * 64
  PRO_KID = "bind-pro"

  class Fixture
    getter org = UUID.random
    getter dep = UUID.random
    getter pro_seed : Bytes = Random::Secure.random_bytes(32)

    def licence(org : UUID = @org, dep : UUID = @dep, tier : String = "team", iat : Time = Time.utc, issuer : String = ISSUER,
                secret : String = SECRET) : String
      claims = L::EntitlementClaims.new(iss: issuer, org: org.to_s, cid: dep.to_s, origin: "https://q.example", tier: tier,
        max_users: 25, max_deployments: 3, sso_allowed: true, iat: iat.to_unix, exp: (Time.utc + 30.days).to_unix)
      L::SmartToken.mint(claims, secret, RSA.to_pem, "bind")
    end

    def pro_ring : Hash(String, Bytes)
      {PRO_KID => L::Ed25519.public_key_for(@pro_seed)}
    end

    getter pro_token_last : String? = nil

    def pro_token(expires_at : Time = Time.utc + 30.days) : String
      @pro_token_last = L::ProToken.mint(subject: @org.to_s, type: L::ProToken::Type::Paid, tier: "team", servers: 3,
        issued_at: expires_at - 30.days, expires_at: expires_at, signing_key: @pro_seed, kid: PRO_KID, deployment: @dep.to_s)
    end

    def settings(iat : Time = Time.utc) : L::Settings
      L::Settings.from_store(JoobQUI::Bootstrap::Document.new({} of String => String, license: licence(iat: iat)), public_keys: KEYS)
    end

    def verifier(http : L::LicenseHTTP, settings : L::Settings = self.settings, clock : -> Time::Instant = -> { Time.instant }) : L::DeploymentVerifier
      L::DeploymentVerifier.new(settings, http: http, public_keys: KEYS, pro_public_keys: pro_ring, clock: clock)
    end

    def redis_key : String
      "#{L::DeploymentVerifier::REDIS_PREFIX}#{@dep}"
    end

    def forget : Nil
      JoobQ::RedisStore.instance.redis.del(redis_key)
      JoobQ::RedisStore.instance.redis.del("#{L::DeploymentVerifier::PRO_REDIS_PREFIX}#{@dep}")
    end
  end

  # A portal stub: answers with a chosen licence and Pro key, refuses with a status, or cannot be reached.
  class Portal < L::LicenseHTTP
    property licence : String
    property pro : String? = nil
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
      JSON.parse({license_key: licence, pro_license_key: pro}.to_json)
    end
  end

  class FakeClock
    property now : Time::Instant = Time.instant

    def proc : -> Time::Instant
      -> { @now }
    end
  end
end

alias LB = LicenceBindingSpec

private def restore_pro_key_after_binding_spec : Nil
  {% if @top_level.has_constant?("ProLicense") %}
    ProLicense.install
  {% else %}
    JoobQPro::Licensing.key = nil
  {% end %}
end

describe "Self-hosted licence binding" do
  it "does not adopt a genuine licence of another deployment or organization from Redis" do
    fx = LB::Fixture.new
    fx.forget
    begin
      other = fx.licence(dep: UUID.random, tier: "enterprise", iat: Time.utc + 1.minute)
      JoobQ::RedisStore.instance.redis.set(fx.redis_key, other)
      fx.verifier(LB::Portal.new(fx.licence)).tier.should eq("team")
      JoobQ::RedisStore.instance.redis.set(fx.redis_key, fx.licence(org: UUID.random, tier: "enterprise", iat: Time.utc + 1.minute))
      fx.verifier(LB::Portal.new(fx.licence)).tier.should eq("team")
      JoobQ::RedisStore.instance.redis.set(fx.redis_key, fx.licence(tier: "enterprise", iat: Time.utc + 1.minute, issuer: "https://elsewhere.example"))
      fx.verifier(LB::Portal.new(fx.licence)).tier.should eq("team")
      # Its own renewal is adopted.
      JoobQ::RedisStore.instance.redis.set(fx.redis_key, fx.licence(tier: "enterprise", iat: Time.utc + 1.minute))
      fx.verifier(LB::Portal.new(fx.licence)).tier.should eq("enterprise")
    ensure
      fx.forget
    end
  end

  it "does not adopt from Redis a licence older than the one it holds" do
    fx = LB::Fixture.new
    fx.forget
    begin
      JoobQ::RedisStore.instance.redis.set(fx.redis_key, fx.licence(tier: "enterprise", iat: Time.utc - 10.days))
      fx.verifier(LB::Portal.new(fx.licence), fx.settings).tier.should eq("team")
    ensure
      fx.forget
    end
  end

  it "refuses a check-in answer that carries another deployment's licence" do
    fx = LB::Fixture.new
    fx.forget
    begin
      verifier = fx.verifier(LB::Portal.new(fx.licence(dep: UUID.random, tier: "enterprise")))
      expect_raises(LB::L::Failure, "invalid_license_response") { verifier.heartbeat!(active_users: 0, version: "spec") }
      verifier.tier.should eq("team")
      JoobQ::RedisStore.instance.redis.get(fx.redis_key).should be_nil
    ensure
      fx.forget
    end
  end

  it "keeps the deployment secret out of Redis, and removes it from a value an earlier version stored" do
    fx = LB::Fixture.new
    fx.forget
    begin
      renewed = fx.licence(tier: "enterprise", iat: Time.utc + 1.minute)
      fx.verifier(LB::Portal.new(renewed)).heartbeat!(active_users: 0, version: "spec")
      stored = JoobQ::RedisStore.instance.redis.get(fx.redis_key).not_nil!
      stored.should_not contain(LB::SECRET)
      stored.should eq(LB::L::SmartToken.signed_part(renewed))
      # A restart reads it back with its own secret.
      fx.verifier(LB::Portal.new(fx.licence)).tier.should eq("enterprise")

      JoobQ::RedisStore.instance.redis.set(fx.redis_key, fx.licence(tier: "enterprise", iat: Time.utc + 2.minutes))
      fx.verifier(LB::Portal.new(fx.licence)).tier.should eq("enterprise")
      JoobQ::RedisStore.instance.redis.get(fx.redis_key).not_nil!.should_not contain(LB::SECRET)
    ensure
      fx.forget
    end
  end

  it "measures the offline grace on the monotonic clock: a wall clock set back does not extend it" do
    fx = LB::Fixture.new
    fx.forget
    clock = LB::FakeClock.new
    portal = LB::Portal.new(fx.licence)
    verifier = fx.verifier(portal, clock: clock.proc)
    begin
      verifier.heartbeat!(active_users: 0, version: "spec")
      portal.down = true
      clock.now += 6.days
      verifier.heartbeat!(active_users: 0, version: "spec").eligible.should be_true
      # Eight days have passed for the process, whatever the wall clock says.
      clock.now += 2.days
      expect_raises(LB::L::Failure, "license_service_unavailable") { verifier.heartbeat!(active_users: 0, version: "spec") }
      verifier.eligible?.should be_false
    ensure
      fx.forget
    end
  end

  # Unpaid is not a revocation: the key the server holds runs out by itself (its expiry, joobq-pro's 7-day grace, then
  # only new Pro work is refused), so a late payment does not fail the work in flight.
  it "keeps the delivered Pro key when the portal answers unpaid (402), and locks the console" do
    fx = LB::Fixture.new
    fx.forget
    portal = LB::Portal.new(fx.licence)
    portal.pro = fx.pro_token
    verifier = fx.verifier(portal)
    begin
      verifier.heartbeat!(active_users: 0, version: "spec")
      portal.refuse = 402
      expect_raises(LB::L::Failure) { verifier.heartbeat!(active_users: 0, version: "spec") }
      verifier.active_pro_token.should_not be_nil
      JoobQ::RedisStore.instance.redis.get(verifier.pro_redis_key).should eq(fx.pro_token_last)
      JoobQPro::Licensing.key.should eq(fx.pro_token_last)
      verifier.eligible?.should be_false
    ensure
      fx.forget
      restore_pro_key_after_binding_spec
    end
  end

  it "adopts its own expired Pro key from Redis at start, so a restart keeps the grace" do
    fx = LB::Fixture.new
    fx.forget
    expired = fx.pro_token(expires_at: Time.utc - 2.days)
    verifier = fx.verifier(LB::Portal.new(fx.licence))
    begin
      JoobQ::RedisStore.instance.redis.set(verifier.pro_redis_key, expired)
      verifier.load_pro_from_redis!.should_not be_nil
      JoobQPro::Licensing.key.should eq(expired)
      JoobQ::RedisStore.instance.redis.get(verifier.pro_redis_key).should eq(expired)
    ensure
      fx.forget
      restore_pro_key_after_binding_spec
    end
  end

  it "takes the delivered Pro key away when the portal disables the deployment or refuses its credentials" do
    {401, 403}.each do |status|
      fx = LB::Fixture.new
      fx.forget
      portal = LB::Portal.new(fx.licence)
      portal.pro = fx.pro_token
      verifier = fx.verifier(portal)
      begin
        verifier.heartbeat!(active_users: 0, version: "spec")
        verifier.active_pro_token.should_not be_nil
        portal.refuse = status
        expect_raises(LB::L::Failure) { verifier.heartbeat!(active_users: 0, version: "spec") }
        verifier.active_pro_token.should be_nil
        JoobQ::RedisStore.instance.redis.get(verifier.pro_redis_key).should be_nil
        verifier.eligible?.should be_false
      ensure
        fx.forget
        restore_pro_key_after_binding_spec
      end
    end
  end
end
