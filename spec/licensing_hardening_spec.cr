require "spec"
require "openssl"
require "openssl/hmac"
require "../src/joobqui"

# Security regressions for the self-hosted licence check. Every example here is written so that it FAILS against the
# pre-hardening code (which decodes licence tokens with JWT alg:none, trusts the heartbeat body, grants unlimited grace
# with no prior check-in, falls back to Starter with no token, and honours JOOBQUI_LICENSE_DEV_BYPASS in any build) and
# PASSES once signatures are verified against baked keys and the fallbacks fail closed.
module LicHardeningSpec
  alias L = JoobQUI::Licensing

  KEYPAIR          = OpenSSL::PKey::RSA.new(2048)
  OTHER_KEYPAIR    = OpenSSL::PKey::RSA.new(2048)
  KID              = "lic-test-1"
  PUBLIC_KEYS      = {KID => KEYPAIR.public_key.to_pem}
  PUBLIC_KEYS_JSON = PUBLIC_KEYS.to_json
  SECRET           = "a" * 64
  ORG              = UUID.random
  DEP              = UUID.random
  ISSUER           = "https://issuer.example"
  ORIGIN           = "https://queues.example"

  def self.claims(exp : Time = Time.utc + 30.days, tier : String = "team") : L::EntitlementClaims
    L::EntitlementClaims.new(
      iss: ISSUER, org: ORG.to_s, cid: DEP.to_s, origin: ORIGIN,
      tier: tier, max_users: 25, max_deployments: 3, sso_allowed: true,
      iat: Time.utc.to_unix, exp: exp.to_unix)
  end

  # A genuine token, signed by the baked test key.
  def self.valid_token(exp : Time = Time.utc + 30.days, tier : String = "team") : String
    L::SmartToken.mint(claims(exp, tier), SECRET, KEYPAIR.to_pem, KID)
  end

  private def self.assemble(header : Hash, payload : L::EntitlementClaims, signature : String) : String
    h = Base64.urlsafe_encode(header.to_json, padding: false)
    p = Base64.urlsafe_encode(payload.to_json, padding: false)
    "#{L::SmartToken::PREFIX}#{h}.#{p}.#{signature}.#{SECRET}"
  end

  # alg:none, empty signature — the classic unsigned-JWT forgery.
  def self.alg_none_token : String
    assemble({"alg" => "none", "typ" => "JWT"}, claims(tier: "enterprise"), "")
  end

  # Algorithm confusion: alg:HS256, signed by HMAC-ing the RS256 *public* key as if it were a shared secret.
  def self.alg_confusion_token : String
    header = {"alg" => "HS256", "typ" => "JWT", "kid" => KID}
    h = Base64.urlsafe_encode(header.to_json, padding: false)
    p = Base64.urlsafe_encode(claims(tier: "enterprise").to_json, padding: false)
    mac = OpenSSL::HMAC.digest(OpenSSL::Algorithm::SHA256, KEYPAIR.public_key.to_pem, "#{h}.#{p}")
    "#{L::SmartToken::PREFIX}#{h}.#{p}.#{Base64.urlsafe_encode(mac, padding: false)}.#{SECRET}"
  end

  # Correctly RS256-signed, but by a key that is NOT in the baked ring (kid still points at the baked key).
  def self.wrong_key_token : String
    L::SmartToken.mint(claims(tier: "enterprise"), SECRET, OTHER_KEYPAIR.to_pem, KID)
  end

  # The settings of a server whose saved licence is *token*, verified against the spec ring.
  def self.stored(token : String) : L::Settings
    L::Settings.from_store(JoobQUI::Bootstrap::Document.new({} of String => String, license: token), {"JOOBQUI_LICENSE_PUBLIC_KEYS" => PUBLIC_KEYS_JSON})
  end

  # Make the baked verification keys resolvable through the normal (default) path, the way a shipped binary would,
  # then restore the environment. The point is never to pass the keys explicitly: the hole is that the DEFAULT path
  # verified nothing.
  def self.with_baked_keys(&)
    previous = ENV["JOOBQUI_LICENSE_PUBLIC_KEYS"]?
    ENV["JOOBQUI_LICENSE_PUBLIC_KEYS"] = PUBLIC_KEYS_JSON
    begin
      yield
    ensure
      if previous
        ENV["JOOBQUI_LICENSE_PUBLIC_KEYS"] = previous
      else
        ENV.delete("JOOBQUI_LICENSE_PUBLIC_KEYS")
      end
    end
  end

  # A heartbeat endpoint that answers 200 with an attacker-chosen body and token.
  class StubHTTP < L::LicenseHTTP
    property body : String
    property fail : Bool = false

    def initialize(@body : String); end

    def get(path : String) : JSON::Any
      raise L::Failure.new(503, "license_service_unavailable") if @fail
      JSON.parse(%({"keys":[]}))
    end

    def post(path : String, params : URI::Params) : JSON::Any
      raise L::Failure.new(503, "license_service_unavailable") if @fail
      JSON.parse(@body)
    end

    def post_json(path : String, body : String) : JSON::Any
      raise L::Failure.new(503, "license_service_unavailable") if @fail
      JSON.parse(@body)
    end
  end

  # A heartbeat endpoint that is always unreachable.
  class DeadHTTP < L::LicenseHTTP
    def get(path : String) : JSON::Any
      raise L::Failure.new(503, "license_service_unavailable")
    end

    def post(path : String, params : URI::Params) : JSON::Any
      raise L::Failure.new(503, "license_service_unavailable")
    end

    def post_json(path : String, body : String) : JSON::Any
      raise L::Failure.new(503, "license_service_unavailable")
    end
  end
end

alias LH = LicHardeningSpec

describe "Self-hosted licence hardening" do
  it "refuses a forged alg:none token saved as the licence" do
    expect_raises(LH::L::Failure) { LH.stored(LH.alg_none_token) }
  end

  it "refuses an algorithm-confusion token (RS256 public key used as an HS256 secret)" do
    expect_raises(LH::L::Failure) { LH.stored(LH.alg_confusion_token) }
  end

  it "refuses a token signed by a key outside the baked ring" do
    expect_raises(LH::L::Failure) { LH.stored(LH.wrong_key_token) }
  end

  it "takes no licence from the environment (the old licence variables are no longer read): only a saved one counts" do
    env = {"JOOBQUI_LICENSE" => LH.valid_token, "JOOBQUI_LICENSE_PUBLIC_KEYS" => LH::PUBLIC_KEYS_JSON, "JOOBQUI_SAAS_CLIENT_SECRET" => LH::SECRET}
    expect_raises(LH::L::Failure, "license_not_connected") { LH::L::Settings.from_store(nil, env) }
  end

  it "ignores a forged renewed token planted in Redis" do
    LH.with_baked_keys do
      settings = LH.stored(LH.valid_token)
      verifier = LH::L::DeploymentVerifier.new(settings, LH::DeadHTTP.new)
      # Plant a forged (alg:none) renewed token at the key the verifier reads.
      JoobQ::RedisStore.instance.redis.set(verifier.redis_key, LH.alg_none_token)
      begin
        verifier.load_from_redis!
        # The forged Redis token must not have taken effect: the entitlement stays the genuine "team" one.
        verifier.tier.should eq("team")
        verifier.entitlement.max_users.should eq(25)
      ensure
        JoobQ::RedisStore.instance.redis.del(verifier.redis_key)
      end
    end
  end

  it "does not adopt an entitlement from a forged heartbeat response" do
    LH.with_baked_keys do
      settings = LH.stored(LH.valid_token)
      forged_body = {
        eligible:        true,
        status:          "active",
        tier:            "enterprise",
        max_users:       0,
        max_deployments: 10,
        sso_allowed:     true,
        paid_until:      (Time.utc + 365.days),
        license_key:     LH.alg_none_token,
      }.to_json
      verifier = LH::L::DeploymentVerifier.new(settings, LH::StubHTTP.new(forged_body))
      begin
        verifier.heartbeat!(active_users: 1)
      rescue LH::L::Failure
        # Acceptable: a response we cannot verify is treated as a failure.
      end
      # The forged body must not have upgraded the deployment to enterprise.
      verifier.tier.should_not eq("enterprise")
    end
  end

  it "grants no grace when the portal is unreachable and there was never a successful check-in" do
    LH.with_baked_keys do
      settings = LH.stored(LH.valid_token)
      verifier = LH::L::DeploymentVerifier.new(settings, LH::DeadHTTP.new)
      verifier.last_successful_heartbeat.should be_nil
      expect_raises(LH::L::Failure) { verifier.heartbeat! }
      verifier.eligible?.should be_false
    end
  end

  it "treats a deployment with no licence token as unlicensed, not Starter" do
    LH.with_baked_keys do
      settings = LH::L::Settings.new(LH::ISSUER, LH::ORIGIN, LH::ORG, LH::DEP, LH::SECRET)
      settings.smart_token.should be_nil
      verifier = LH::L::DeploymentVerifier.new(settings, LH::DeadHTTP.new)
      verifier.eligible?.should be_false
      verifier.status.should eq("unlicensed")
    end
  end

  it "ignores JOOBQUI_LICENSE_DEV_BYPASS in a build without the dev_bypass flag" do
    # The default build (and every CI run) compiles without -Ddev_bypass, so the escape hatch is absent entirely.
    LH::L::Settings.dev_bypass?({"JOOBQUI_LICENSE_DEV_BYPASS" => "true"}).should be_false
  end

  it "trusts only the compiled-in keys in a release build, whatever the environment supplies" do
    # A release build has OVERRIDE_ALLOWED false: a customer-chosen key ring would let them sign their own licence.
    {
      {"JOOBQUI_LICENSE_PUBLIC_KEYS" => LH::PUBLIC_KEYS_JSON},
      {"JOOBQUI_LICENSE_PUBLIC_KEYS_FILE" => "/nonexistent/keys.json"},
    }.each do |env|
      LH::L::TrustedKeys.resolve(env, override_allowed: false).should eq(LH::L::TrustedKeys::BAKED.empty? ? nil : LH::L::TrustedKeys::BAKED)
      LH::L::TrustedKeys.ignored_override?(env, override_allowed: false).should be_true
    end
    LH::L::TrustedKeys.ignored_override?({} of String => String, override_allowed: false).should be_false
    # The spec build (not --release) still reads the override, which these specs rely on.
    {% unless flag?(:release) %}
      LH::L::TrustedKeys::OVERRIDE_ALLOWED.should be_true
    {% end %}
    LH::L::TrustedKeys.resolve({"JOOBQUI_LICENSE_PUBLIC_KEYS" => LH::PUBLIC_KEYS_JSON}).should eq(LH::PUBLIC_KEYS)

    # So a licence the customer signed with the key they supplied verifies against nothing.
    (LH::L::TrustedKeys.resolve({"JOOBQUI_LICENSE_PUBLIC_KEYS" => LH::PUBLIC_KEYS_JSON}, override_allowed: false) || {} of String => String)
      .has_key?(LH::KID).should be_false

    forged = {"forged-kid" => "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"}.to_json
    pro = LH::L::ProTrustedKeys.resolve({"JOOBQ_PRO_PUBLIC_KEYS" => forged}, override_allowed: false)
    pro.has_key?("forged-kid").should be_false
    LH::L::ProTrustedKeys.ignored_override?({"JOOBQ_PRO_PUBLIC_KEYS" => forged}, override_allowed: false).should be_true
  end

  it "has the portal's licence key compiled in, under the id the portal signs with" do
    baked = LH::L::TrustedKeys::BAKED
    baked.should_not be_empty
    LH::L::TrustedKeys.validate!(baked) # an id, an RSA public key, 2048 bits or more
    # The id is the portal's JOOBQUI_AUTH_KEY_ID: a licence signed under another id finds no key here.
    blueprint = File.read(File.join(__DIR__, "..", "render.yaml"))
    portal_id = blueprint.match(/- key: JOOBQUI_AUTH_KEY_ID\s+value: (\S+)/).not_nil![1]
    baked.has_key?(portal_id).should be_true
    LH::L::TrustedKeys.resolve({} of String => String, override_allowed: false).should eq(baked)
  end

  it "has the portal's Pro signing key compiled in, and not the development key" do
    blueprint = File.read(File.join(__DIR__, "..", "render.yaml"))
    portal_id = blueprint.match(/- key: JOOBQ_PRO_LICENSE_SIGNING_KID\s+value: (\S+)/).not_nil![1]
    LH::L::ProTrustedKeys::BAKED.has_key?(portal_id).should be_true
    LH::L::ProSigningKey::DEFAULT_KID.should eq(portal_id)
    LH::L::ProTrustedKeys::BAKED.has_key?("joobq-pro-2026-11").should be_false
    # joobq-pro verifies the same keys itself: the two lists must agree, or a key the portal signs is refused there.
    JoobQPro::Licensing::PUBLIC_KEYS.should eq(LH::L::ProTrustedKeys::BAKED)
  end
end
