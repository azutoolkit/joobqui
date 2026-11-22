require "spec"
require "../src/services/api"

# A self-hosted process runs only on a JoobQ Pro key issued to its own verified licence: its organization, and for a
# paid key its deployment. Before the binding, any valid key reached joobq-pro.
module ProKeyBindingSpec
  alias L = JoobQUI::Licensing

  class Fixture
    getter rsa : OpenSSL::PKey::RSA = OpenSSL::PKey::RSA.new(2048)
    getter pro_seed : Bytes = Random::Secure.random_bytes(32)
    getter org : UUID = UUID.random
    getter dep : UUID = UUID.random

    def ring : Hash(String, Bytes)
      {"bind" => L::Ed25519.public_key_for(@pro_seed)}
    end

    def settings(exp : Time = Time.utc + 30.days) : L::Settings
      claims = L::EntitlementClaims.new(iss: "https://issuer.example", org: @org.to_s, cid: @dep.to_s,
        origin: "https://q.example", tier: "team", max_users: 5, max_deployments: 1, sso_allowed: false,
        iat: (exp - 60.days).to_unix, exp: exp.to_unix)
      token = L::SmartToken.mint(claims, "a" * 64, @rsa.to_pem)
      L::Settings.from_store(JoobQUI::Bootstrap::Document.new({} of String => String, license: token), public_keys: {"test" => @rsa.public_key.to_pem})
    end

    def public_keys : Hash(String, String)
      {"test" => @rsa.public_key.to_pem}
    end

    def pro(type = L::ProToken::Type::Paid, org : String = @org.to_s, dep : String = @dep.to_s, exp : Time = Time.utc + 10.days) : String
      L::ProToken.mint(subject: org, type: type, tier: "team", servers: 1, issued_at: exp - 11.days, expires_at: exp,
        signing_key: @pro_seed, kid: "bind", deployment: type.paid? ? dep : nil)
    end
  end
end

alias PKB = ProKeyBindingSpec

private def choose(fx, delivered = nil, env = {} of String => String)
  PKB::L::ProKeyBinding.choose(fx.settings, delivered, env, keys: fx.ring)
end

describe JoobQUI::Licensing::ProKeyBinding do
  it "hands joobq-pro the development verification keys, never in a release build or without the variable" do
    fx = PKB::Fixture.new
    env = {"JOOBQ_PRO_PUBLIC_KEYS" => {"bind" => Base64.urlsafe_encode(fx.ring["bind"], padding: false)}.to_json}
    handed = [] of Hash(String, Bytes)
    install = ->(keys : Hash(String, Bytes)) { handed << keys; nil }

    PKB::L::ProKeyBinding.trust_override!(env, true, install).should be_true
    handed.size.should eq(1)
    # A key the local portal signs is one joobq-pro would now verify.
    PKB::L::ProToken.verify?(fx.pro, handed.first).should_not be_nil

    PKB::L::ProKeyBinding.trust_override!(env, false, install).should be_false
    PKB::L::ProKeyBinding.trust_override!({} of String => String, true, install).should be_false
    PKB::L::ProKeyBinding.trust_override!({"JOOBQ_PRO_PUBLIC_KEYS" => "not json"}, true, install).should be_false
    # joobq-pro refuses the replacement in production: the start goes on with the embedded keys.
    refuse = ->(_keys : Hash(String, Bytes)) { raise JoobQPro::LicenseError.new("trusted license keys cannot be replaced in production") }
    PKB::L::ProKeyBinding.trust_override!(env, true, refuse).should be_false
    handed.size.should eq(1)
  end

  it "accepts the deployment's own paid key and the organization's trial key" do
    fx = PKB::Fixture.new
    paid = fx.pro
    choose(fx, paid).should eq(paid)
    trial = fx.pro(PKB::L::ProToken::Type::Trial)
    choose(fx, nil, {"JOOBQ_PRO_LICENSE" => trial}).should eq(trial)
  end

  it "holds a trial key that names a deployment to that deployment" do
    fx = PKB::Fixture.new
    mint = ->(deployment : String) do
      PKB::L::ProToken.mint(subject: fx.org.to_s, type: PKB::L::ProToken::Type::Trial, tier: "trial", servers: 1,
        issued_at: Time.utc, expires_at: Time.utc + 1.day, signing_key: fx.pro_seed, kid: "bind", deployment: deployment)
    end
    own = mint.call(fx.dep.to_s)
    choose(fx, own).should eq(own)                        # the key the portal hands a trial server at its check-in
    choose(fx, mint.call(UUID.random.to_s)).should be_nil # another server's trial key, copied here
    claims = PKB::L::ProToken.verify?(mint.call(UUID.random.to_s), fx.ring).not_nil!
    PKB::L::ProKeyBinding.refusal(claims, fx.settings).should eq("it was issued to another deployment")
  end

  it "refuses a key issued to another organization or another deployment, expired or not" do
    fx = PKB::Fixture.new
    {
      fx.pro(org: UUID.random.to_s),
      fx.pro(dep: UUID.random.to_s),
      fx.pro(PKB::L::ProToken::Type::Trial, org: UUID.random.to_s),
      fx.pro(org: UUID.random.to_s, exp: Time.utc - 1.minute),
      fx.pro(dep: UUID.random.to_s, exp: Time.utc - 1.minute),
    }.each do |foreign|
      choose(fx, foreign).should be_nil
      choose(fx, nil, {"JOOBQ_PRO_LICENSE" => foreign}).should be_nil
    end
  end

  # joobq-pro reads the expiry itself: 7 days of grace for a paid key, then only new Pro work is refused. Dropping
  # the key here would turn a lapse (or a restart during one) into "no key", which fails the work in flight.
  it "keeps this licence's own expired key when no valid key replaces it" do
    fx = PKB::Fixture.new
    expired = fx.pro(exp: Time.utc - 1.minute)
    choose(fx, expired).should eq(expired)
    choose(fx, nil, {"JOOBQ_PRO_LICENSE" => expired}).should eq(expired)
    PKB::L::ProKeyBinding.refusal(PKB::L::ProToken.verify?(expired, fx.ring).not_nil!, fx.settings).should eq("it has expired")
  end

  it "prefers a valid key over an expired one, whatever the order of the sources" do
    fx = PKB::Fixture.new
    expired = fx.pro(exp: Time.utc - 1.minute)
    valid = fx.pro(PKB::L::ProToken::Type::Trial)
    choose(fx, expired, {"JOOBQ_PRO_LICENSE" => valid}).should eq(valid)
    choose(fx, valid, {"JOOBQ_PRO_LICENSE" => expired}).should eq(valid)
  end

  it "refuses a paid key that names no deployment" do
    fx = PKB::Fixture.new
    claims = PKB::L::ProToken::Claims.new(kid: "bind", subject: fx.org.to_s, type: PKB::L::ProToken::Type::Paid, tier: "team",
      features: ["*"], servers: 1, issued_at: Time.utc, expires_at: Time.utc + 1.day)
    PKB::L::ProKeyBinding.refusal(claims, fx.settings).should eq("it names no deployment")
  end

  it "binds nothing to a licence whose ids are not signed (a licence it cannot verify)" do
    fx = PKB::Fixture.new
    paid = fx.pro
    legacy = PKB::L::Settings.new("https://issuer.example", "https://q.example", fx.org, fx.dep, "a" * 64)
    legacy.verified?.should be_false
    PKB::L::ProKeyBinding.choose(legacy, paid, keys: fx.ring).should be_nil
    fx.settings.verified?.should be_true
    unverified = PKB::L::Settings.from_smart_token(fx.settings.smart_token.not_nil!.raw, public_keys: nil)
    unverified.verified?.should be_false
    PKB::L::ProKeyBinding.choose(unverified, paid, keys: fx.ring).should be_nil
  end

  it "when enforced, installs the key the check-in delivered through Redis, and none for a foreign one" do
    fx = PKB::Fixture.new
    settings = fx.settings
    key = "#{PKB::L::DeploymentVerifier::PRO_REDIS_PREFIX}#{settings.client_id}"
    previous = JoobQPro::Licensing.key
    redis = JoobQ::RedisStore.instance.redis
    begin
      PKB::L::ProKeyBinding.enforced = true
      own = fx.pro
      redis.set(key, own)
      PKB::L::ProKeyBinding.delivered(settings).should eq(own)
      # apply! verifies against the process's trusted keys; the spec's ring stands in through choose.
      PKB::L::ProKeyBinding.install(PKB::L::ProKeyBinding.choose(settings, PKB::L::ProKeyBinding.delivered(settings), keys: fx.ring))
      JoobQPro::Licensing.key.should eq(own)
      redis.set(key, fx.pro(dep: UUID.random.to_s))
      PKB::L::ProKeyBinding.install(PKB::L::ProKeyBinding.choose(settings, PKB::L::ProKeyBinding.delivered(settings), keys: fx.ring))
      JoobQPro::Licensing.key.should eq("")
      PKB::L::ProKeyBinding.apply!(nil) # no licence: no Pro
      JoobQPro::Licensing.key.should eq("")
    ensure
      PKB::L::ProKeyBinding.enforced = false
      redis.del(key)
      JoobQPro::Licensing.key = previous
    end
  end

  it "looks for a first key every minute, and every 15 minutes once it has one" do
    PKB::L::ProKeyBinding.refresh_interval(false).should eq(1.minute)
    PKB::L::ProKeyBinding.refresh_interval(true).should eq(15.minutes)
  end

  it "gives no Pro to a process without a licence, whatever key it is handed" do
    fx = PKB::Fixture.new
    paid = fx.pro
    PKB::L::ProKeyBinding.choose(nil, paid, {"JOOBQ_PRO_LICENSE" => paid}, keys: fx.ring).should be_nil
  end

  it "prefers the key the check-in delivered, then JOOBQ_PRO_LICENSE, then JOOBQ_PRO_LICENSE_FILE, skipping refused ones" do
    fx = PKB::Fixture.new
    paid = fx.pro
    trial = fx.pro(PKB::L::ProToken::Type::Trial)
    foreign = fx.pro(org: UUID.random.to_s)
    file = File.tempfile("pro", ".key")
    begin
      File.write(file.path, trial)
      choose(fx, paid, {"JOOBQ_PRO_LICENSE" => trial}).should eq(paid)
      choose(fx, foreign, {"JOOBQ_PRO_LICENSE" => foreign, "JOOBQ_PRO_LICENSE_FILE" => file.path}).should eq(trial)
      choose(fx, nil, {"JOOBQ_PRO_LICENSE" => "not-a-key"}).should be_nil
    ensure
      file.delete
    end
  end

  it "installs the chosen key as joobq-pro's explicit key, and an empty key when none is acceptable" do
    fx = PKB::Fixture.new
    previous = JoobQPro::Licensing.key
    begin
      PKB::L::ProKeyBinding.install(nil)
      JoobQPro::Licensing.key.should eq("")
      # An empty explicit key wins over JOOBQ_PRO_LICENSE: a hand-set key never reaches joobq-pro by itself.
      ENV["JOOBQ_PRO_LICENSE"] = fx.pro(org: UUID.random.to_s)
      JoobQPro::Licensing.licensed?.should be_false
      own = fx.pro
      PKB::L::ProKeyBinding.install(own)
      JoobQPro::Licensing.key.should eq(own)
    ensure
      ENV.delete("JOOBQ_PRO_LICENSE")
      JoobQPro::Licensing.key = previous
    end
  end

  it "does nothing outside the self-hosted binary (apply! is a no-op unless enforced)" do
    previous = JoobQPro::Licensing.key
    PKB::L::ProKeyBinding.enforced?.should be_false
    PKB::L::ProKeyBinding.apply!(nil)
    JoobQPro::Licensing.key.should eq(previous)
  end
  describe "for a worker that joined by token" do
    after_each { PKB::L::ProKeyBinding.leave }

    it "verifies the licence's signed part against the trusted keys, without the check-in secret" do
      fx = PKB::Fixture.new
      jwt = fx.settings.smart_token.not_nil!.jwt_token
      joined = PKB::L::Settings.from_claims(jwt, {"test" => fx.rsa.public_key.to_pem})
      joined.verified?.should be_true
      joined.organization_id.should eq(fx.org)
      joined.client_id.should eq(fx.dep)
      joined.secret.should_not eq("a" * 64)
      joined.source.should eq("join")
      # Another key pair, no keys, a tampered token: refused.
      expect_raises(PKB::L::Failure) { PKB::L::Settings.from_claims(jwt, {"test" => OpenSSL::PKey::RSA.new(2048).public_key.to_pem}) }
      expect_raises(PKB::L::Failure) { PKB::L::Settings.from_claims(jwt, nil) }
      header, payload, signature = jwt.split('.')
      forged = Base64.urlsafe_encode(Base64.decode_string(payload).sub(fx.org.to_s, UUID.random.to_s), padding: false)
      expect_raises(PKB::L::Failure) { PKB::L::Settings.from_claims("#{header}.#{forged}.#{signature}", {"test" => fx.rsa.public_key.to_pem}) }
    end

    it "takes the bundle's key first, under the same rules: another organization's or deployment's key is refused" do
      fx = PKB::Fixture.new
      own = fx.pro
      PKB::L::ProKeyBinding.choose(fx.settings, nil, {} of String => String, keys: fx.ring, bundled: own).should eq(own)
      trial = fx.pro(PKB::L::ProToken::Type::Trial)
      PKB::L::ProKeyBinding.choose(fx.settings, nil, {"JOOBQ_PRO_LICENSE" => trial}, keys: fx.ring, bundled: own).should eq(own)
      {fx.pro(org: UUID.random.to_s), fx.pro(dep: UUID.random.to_s), fx.pro(org: UUID.random.to_s, exp: Time.utc - 1.minute)}.each do |foreign|
        PKB::L::ProKeyBinding.choose(fx.settings, nil, {} of String => String, keys: fx.ring, bundled: foreign).should be_nil
      end
    end

    it "runs on the bundle's licence and reads no key from Redis" do
      fx = PKB::Fixture.new
      jwt = fx.settings.smart_token.not_nil!.jwt_token
      PKB::L::ProKeyBinding.join(jwt, fx.pro, {"test" => fx.rsa.public_key.to_pem})
      PKB::L::ProKeyBinding.joined?.should be_true
      PKB::L::ProKeyBinding.enforced?.should be_true
      settings = PKB::L::ProKeyBinding.current_settings.should_not be_nil
      settings.organization_id.should eq(fx.org)
      PKB::L::ProKeyBinding.delivered(settings).should be_nil
      PKB::L::ProKeyBinding.choose(settings, nil, {} of String => String, keys: fx.ring).should eq(PKB::L::ProKeyBinding.bundled)
      # A licence that cannot be verified: no licence, so no Pro key passes.
      PKB::L::ProKeyBinding.join("not.a.jwt", fx.pro, {"test" => fx.rsa.public_key.to_pem})
      PKB::L::ProKeyBinding.current_settings.should be_nil
      PKB::L::ProKeyBinding.choose(nil, nil, {} of String => String, keys: fx.ring).should be_nil
    end

    it "replaces the licence and the key together: a reader never sees one bundle's licence with another's key" do
      one, two = PKB::Fixture.new, PKB::Fixture.new
      keys = {one.pro => one.org, two.pro => two.org}
      jwts = {one.settings.smart_token.not_nil!.jwt_token, two.settings.smart_token.not_nil!.jwt_token}
      PKB::L::ProKeyBinding.join(jwts[0], keys.keys[0], one.public_keys)
      before = PKB::L::ProKeyBinding.state
      PKB::L::ProKeyBinding.join(jwts[1], keys.keys[1], two.public_keys)
      before.licence.not_nil!.organization_id.should eq(one.org)
      before.bundled.should eq(keys.keys[0])
      done = Channel(Nil).new
      spawn do
        20.times do |i|
          fx = i.even? ? one : two
          PKB::L::ProKeyBinding.join(jwts[i % 2], keys.keys[i % 2], fx.public_keys)
          Fiber.yield
        end
        done.send(nil)
      end
      mixed = 0
      finished = false
      until finished
        snapshot = PKB::L::ProKeyBinding.state
        mixed += 1 unless keys[snapshot.bundled.not_nil!] == snapshot.licence.not_nil!.organization_id
        select
        when done.receive
          finished = true
        else
          Fiber.yield
        end
      end
      # The reader takes `state` (one value read under the lock) between the writer's steps; with one worker thread it
      # only runs at the writer's `Fiber.yield`, so a mixed pair would come from `join` replacing the two fields apart,
      # which is what this guards. CI also runs it with CRYSTAL_WORKERS=4, where the two fibers can run at once.
      mixed.should eq(0)
    end

    it "takes a licence past its expiry as who the key belongs to, as the web process does: the Pro key's own expiry decides" do
      fx = PKB::Fixture.new
      lapsed = fx.settings(exp: Time.utc - 1.day)
      # The web process reads such a licence from its store without looking at the expiry.
      lapsed.verified?.should be_true
      joined = PKB::L::Settings.from_claims(lapsed.smart_token.not_nil!.jwt_token, fx.public_keys)
      PKB::L::ProKeyBinding.choose(joined, nil, {} of String => String, keys: fx.ring, bundled: fx.pro).should eq(fx.pro)
      PKB::L::ProKeyBinding.choose(lapsed, nil, {} of String => String, keys: fx.ring, bundled: fx.pro).should eq(fx.pro)
      # Once the server stops renewing the key, it expires. The worker keeps it: joobq-pro applies the grace, then
      # refuses only new Pro work.
      expired = fx.pro(exp: Time.utc - 1.second)
      PKB::L::ProKeyBinding.choose(joined, nil, {} of String => String, keys: fx.ring, bundled: expired).should eq(expired)
    end
  end
end
