require "spec"
require "../src/services/api"

# Self-hosted Pro token distribution and grace: the DeploymentVerifier adopts a verified Pro token issued to its own
# licence from a heartbeat, writes it to Redis and makes it joobq-pro's key; never adopts an unverifiable one or one
# issued to another organization or deployment; keeps the 7-day grace window; and keeps Core working when Pro is absent.
module ProDistributionSpec
  alias L = JoobQUI::Licensing

  # RS256 licence keypair + Ed25519 Pro keypair + settings, all throwaway.
  class Fixture
    getter rsa : OpenSSL::PKey::RSA
    getter licence_keys : Hash(String, String)
    getter pro_seed : Bytes
    getter pro_kid : String
    getter pro_ring : Hash(String, Bytes)
    getter org : UUID
    getter dep : UUID
    getter secret : String

    def initialize
      @rsa = OpenSSL::PKey::RSA.new(2048)
      @licence_keys = {"test" => @rsa.public_key.to_pem}
      @pro_seed = Random::Secure.random_bytes(32)
      @pro_kid = "pro-dist"
      @pro_ring = {@pro_kid => L::Ed25519.public_key_for(@pro_seed)}
      @org = UUID.random
      @dep = UUID.random
      @secret = "a" * 64
    end

    def licence_token(exp : Time = Time.utc + 30.days, iat : Time = Time.utc) : String
      claims = L::EntitlementClaims.new(iss: "https://issuer.example", org: @org.to_s, cid: @dep.to_s,
        origin: "https://q.example", tier: "team", max_users: 25, max_deployments: 3, sso_allowed: true,
        iat: iat.to_unix, exp: exp.to_unix)
      L::SmartToken.mint(claims, @secret, @rsa.to_pem)
    end

    def pro_token(type : L::ProToken::Type = L::ProToken::Type::Paid, exp : Time = Time.utc + 30.days,
                  org : String = @org.to_s, dep : String? = @dep.to_s) : String
      L::ProToken.mint(subject: org, type: type, tier: "team", servers: 3,
        issued_at: Time.utc, expires_at: exp, signing_key: @pro_seed, kid: @pro_kid, deployment: type.paid? ? dep : nil)
    end

    def settings(connected_at : Time = Time.utc) : L::Settings
      L::Settings.from_store(JoobQUI::Bootstrap::Document.new({} of String => String, license: licence_token(iat: connected_at)), public_keys: @licence_keys)
    end

    def verifier(http : L::LicenseHTTP, clock : -> Time::Instant = -> { Time.instant }, connected_at : Time = Time.utc) : L::DeploymentVerifier
      L::DeploymentVerifier.new(settings(connected_at), http: http, public_keys: @licence_keys, pro_public_keys: @pro_ring, clock: clock)
    end

    # What a restart finds: the licence the last check-in renewed, kept in Redis, and a portal that does not answer.
    def restarted(renewed_at : Time, clock : -> Time::Instant = -> { Time.instant }) : L::DeploymentVerifier
      renewed = L::SmartToken.signed_part(licence_token(iat: renewed_at))
      JoobQ::RedisStore.instance.redis.set("#{L::DeploymentVerifier::REDIS_PREFIX}#{@dep}", renewed)
      # The licence saved when the server connected is older than any renewal.
      verifier(HeartbeatHTTP.new(licence_token, pro_token).tap { |http| http.failing = true }, clock, Time.utc - 30.days)
    end
  end

  # A heartbeat endpoint stub returning a chosen licence_key and pro_license_key (or failing).
  class HeartbeatHTTP < L::LicenseHTTP
    property licence : String
    property pro : String?
    property failing = false

    def initialize(@licence : String, @pro : String? = nil)
    end

    def post(path : String, params : URI::Params) : JSON::Any
      JSON.parse("{}")
    end

    def post_json(path : String, body : String) : JSON::Any
      raise L::Failure.new(503, "license_service_unavailable") if failing
      JSON.parse({license_key: @licence, pro_license_key: @pro}.to_json)
    end
  end
end

module ProDistributionSpec
  # A heartbeat endpoint that answers only once the spec releases it.
  class SlowHTTP < HeartbeatHTTP
    getter release = ::Channel(Nil).new(1)

    def post_json(path : String, body : String) : JSON::Any
      @release.receive
      super
    end
  end
end

alias PD = ProDistributionSpec

# Adoption hands joobq-pro its key; give the rest of the suite back its own licence afterwards.
private def restore_pro_key : Nil
  {% if @top_level.has_constant?("ProLicense") %}
    ProLicense.install
  {% else %}
    JoobQPro::Licensing.key = nil
  {% end %}
end

describe "Self-hosted Pro token distribution" do
  it "keeps the grace window at 7 days" do
    JoobQUI::Licensing::DeploymentVerifier::GRACE_WINDOW.should eq(7.days)
  end

  it "adopts a verified Pro token on heartbeat: writes it to Redis and makes it joobq-pro's key" do
    fx = PD::Fixture.new
    pro = fx.pro_token
    http = PD::HeartbeatHTTP.new(fx.licence_token, pro)
    verifier = fx.verifier(http)
    verifier.heartbeat!(active_users: 1, version: "spec")
    claims = verifier.active_pro_token.not_nil!
    claims.type.paid?.should be_true
    claims.deployment.should eq(fx.dep.to_s)
    JoobQ::RedisStore.instance.redis.get(verifier.pro_redis_key).should eq(pro)
    JoobQPro::Licensing.key.should eq(pro)
  ensure
    restore_pro_key
  end

  it "never writes an unverifiable (forged) Pro token" do
    fx = PD::Fixture.new
    forged = fx.pro_token
    # Flip a signature byte.
    h, c, s = forged.split('.')
    bad = "#{h}.#{c}.#{s.sub(0, s[0] == 'A' ? 'B' : 'A')}"
    http = PD::HeartbeatHTTP.new(fx.licence_token, bad)
    verifier = fx.verifier(http)
    JoobQ::RedisStore.instance.redis.del(verifier.pro_redis_key)
    verifier.heartbeat!(active_users: 0, version: "spec")
    verifier.active_pro_token.should be_nil
    JoobQ::RedisStore.instance.redis.get(verifier.pro_redis_key).should be_nil
  end

  it "turns Pro off (no token) while the licence entitlement still works when the portal omits a Pro token" do
    fx = PD::Fixture.new
    http = PD::HeartbeatHTTP.new(fx.licence_token, nil) # no pro_license_key => revoked/ineligible
    verifier = fx.verifier(http)
    JoobQ::RedisStore.instance.redis.del(verifier.pro_redis_key)
    ent = verifier.heartbeat!(active_users: 0, version: "spec")
    ent.eligible.should be_true # Core/licence keeps working
    verifier.active_pro_token.should be_nil
  end

  it "keeps the licence eligible within the 7-day grace after one successful check-in, then fails closed when unreachable with no prior check-in" do
    fx = PD::Fixture.new
    http = PD::HeartbeatHTTP.new(fx.licence_token, fx.pro_token)
    verifier = fx.verifier(http)
    verifier.heartbeat!(active_users: 0, version: "spec") # one success records last_successful_heartbeat
    http.failing = true
    # Within grace (last check-in just now): entitlement is kept, no raise.
    ent = verifier.heartbeat!(active_users: 0, version: "spec")
    ent.eligible.should be_true

    # A deployment that never checked in (nothing renewed in Redis) has no grace: unreachable fails closed.
    never = PD::Fixture.new
    cold = never.verifier(PD::HeartbeatHTTP.new(never.licence_token, never.pro_token).tap { |h| h.failing = true })
    expect_raises(JoobQUI::Licensing::Failure) { cold.heartbeat!(active_users: 0, version: "spec") }
    cold.eligible?.should be_false
  end

  it "keeps the grace across a restart: a process that starts while the portal is down runs on the last renewed licence" do
    fx = PD::Fixture.new
    before = fx.verifier(PD::HeartbeatHTTP.new(fx.licence_token, fx.pro_token))
    before.heartbeat!(active_users: 0, version: "spec") # the check-in before the outage; it renews the licence in Redis

    after = fx.verifier(PD::HeartbeatHTTP.new(fx.licence_token, fx.pro_token).tap { |h| h.failing = true })
    after.heartbeat!(active_users: 0, version: "spec").eligible.should be_true
    after.eligible?.should be_true
    after.last_successful_heartbeat.should_not be_nil
  end

  it "resumes only what is left of the grace: the days before the restart count" do
    fx = PD::Fixture.new
    started = Time.instant
    elapsed = Time::Span.zero
    verifier = fx.restarted(Time.utc - 6.days, -> { started + elapsed })
    verifier.heartbeat!(active_users: 0, version: "spec").eligible.should be_true # day 6 of 7

    elapsed = 2.days # day 8: one restart did not buy another week
    expect_raises(JoobQUI::Licensing::Failure) { verifier.heartbeat!(active_users: 0, version: "spec") }
    verifier.eligible?.should be_false
  end

  it "gives a restart no grace when the last check-in is older than the window" do
    fx = PD::Fixture.new
    verifier = fx.restarted(Time.utc - 8.days)
    expect_raises(JoobQUI::Licensing::Failure) { verifier.heartbeat!(active_users: 0, version: "spec") }
  end

  it "gives a restart no grace on a licence dated in the future (a host clock set back)" do
    fx = PD::Fixture.new
    verifier = fx.restarted(Time.utc + 1.hour)
    expect_raises(JoobQUI::Licensing::Failure) { verifier.heartbeat!(active_users: 0, version: "spec") }
  end

  it "clears a previously distributed Pro token when the portal stops returning one (revocation takes effect)" do
    fx = PD::Fixture.new
    http = PD::HeartbeatHTTP.new(fx.licence_token, fx.pro_token)
    verifier = fx.verifier(http)
    verifier.heartbeat!(active_users: 0, version: "spec")
    JoobQ::RedisStore.instance.redis.get(verifier.pro_redis_key).should_not be_nil
    verifier.active_pro_token.should_not be_nil
    # The portal now returns no Pro token (deployment revoked / ineligible).
    http.pro = nil
    verifier.heartbeat!(active_users: 0, version: "spec")
    verifier.active_pro_token.should be_nil
    JoobQ::RedisStore.instance.redis.get(verifier.pro_redis_key).should be_nil
    JoobQPro::Licensing.key.should eq("") # an explicit empty key: joobq-pro reads it as no key
  ensure
    restore_pro_key
  end

  it "refuses a Pro token issued to another organization or another deployment" do
    fx = PD::Fixture.new
    {
      fx.pro_token(org: UUID.random.to_s),
      fx.pro_token(dep: UUID.random.to_s),
    }.each do |foreign|
      verifier = fx.verifier(PD::HeartbeatHTTP.new(fx.licence_token, foreign))
      JoobQ::RedisStore.instance.redis.del(verifier.pro_redis_key)
      verifier.heartbeat!(active_users: 0, version: "spec")
      verifier.active_pro_token.should be_nil
      JoobQ::RedisStore.instance.redis.get(verifier.pro_redis_key).should be_nil
    end
  ensure
    restore_pro_key
  end

  it "checks in once at start when it has no Pro key, so a first start has Pro before the server builds its Pro objects" do
    fx = PD::Fixture.new
    pro = fx.pro_token
    http = PD::HeartbeatHTTP.new(fx.licence_token, pro)
    verifier = fx.verifier(http)
    JoobQ::RedisStore.instance.redis.del(verifier.pro_redis_key)
    verifier.active_pro_token.should be_nil
    ProLicense.without do
      verifier.first_check_in!.should be_true
      verifier.active_pro_token.not_nil!.deployment.should eq(fx.dep.to_s)
      JoobQPro::Licensing.key.should eq(pro)
      # With a key already stored there is nothing to wait for.
      fx.verifier(PD::HeartbeatHTTP.new(fx.licence_token, pro)).first_check_in!.should be_false
    end
    # A process that already runs Pro (a hand-set key of its licence) does not wait either.
    JoobQPro::Licensing.licensed?.should be_true
    fresh = fx.verifier(PD::HeartbeatHTTP.new(fx.licence_token, pro))
    JoobQ::RedisStore.instance.redis.del(fresh.pro_redis_key)
    fresh.first_check_in!.should be_false
  ensure
    restore_pro_key
  end

  it "does not hold the start for longer than the wait when the portal is slow, and adopts the key when it answers" do
    fx = PD::Fixture.new
    pro = fx.pro_token
    http = PD::SlowHTTP.new(fx.licence_token, pro)
    verifier = fx.verifier(http)
    JoobQ::RedisStore.instance.redis.del(verifier.pro_redis_key)
    ProLicense.without do
      started = Time.instant
      verifier.first_check_in!(wait: 200.milliseconds).should be_true
      waited = Time.instant - started
      waited.should be >= 150.milliseconds
      waited.should be < 2.seconds
      verifier.active_pro_token.should be_nil # still in flight
      http.release.send(nil)
      10.times { break if verifier.active_pro_token; sleep 50.milliseconds }
      verifier.active_pro_token.not_nil!.deployment.should eq(fx.dep.to_s)
    end
  ensure
    restore_pro_key
  end

  it "adopts a Pro token persisted in Redis on boot (after verifying it)" do
    fx = PD::Fixture.new
    pro = fx.pro_token
    # Pre-seed Redis as a previous run would have.
    probe = fx.verifier(PD::HeartbeatHTTP.new(fx.licence_token, nil))
    JoobQ::RedisStore.instance.redis.set(probe.pro_redis_key, pro)
    reborn = fx.verifier(PD::HeartbeatHTTP.new(fx.licence_token, nil))
    reborn.active_pro_token.not_nil!.subject.should eq(fx.org.to_s)
  ensure
    restore_pro_key
  end
end
