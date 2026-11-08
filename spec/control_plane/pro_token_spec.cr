require "spec"
require "../../src/services/api"
require "../../src/services/licensing/pro_issuer"

# Offline unit specs for the Pro entitlement token: Ed25519 sign/verify, the wire format joobq-pro accepts, and the
# per-customer TTL cap. A throwaway keypair is generated at runtime (never committed).
module ProTokenSpec
  alias L = JoobQUI::Licensing

  # A fresh Ed25519 keypair for a test, with a test kid and its verification ring.
  def self.keypair(kid : String = "pro-test") : {L::ProSigningKey::Key, Hash(String, Bytes)}
    seed = Random::Secure.random_bytes(32)
    pub = L::Ed25519.public_key_for(seed)
    {L::ProSigningKey::Key.new(seed, kid), {kid => pub}}
  end
end

describe JoobQUI::Licensing::ProToken do
  key, ring = ProTokenSpec.keypair

  it "mints and verifies a paid token round-trip with the expected claims" do
    now = Time.utc
    token = JoobQUI::Licensing::ProToken.mint(
      subject: "org-123", type: JoobQUI::Licensing::ProToken::Type::Paid, tier: "team", servers: 3,
      issued_at: now, expires_at: now + 30.days, signing_key: key.seed, kid: key.kid, deployment: "dep-123")
    claims = JoobQUI::Licensing::ProToken.verify?(token, ring)
    claims.should_not be_nil
    claims = claims.not_nil!
    claims.type.paid?.should be_true
    claims.subject.should eq("org-123")
    claims.tier.should eq("team")
    claims.servers.should eq(3)
    claims.features.should eq(["*"])
  end

  it "rejects a token whose signature was tampered with (forged)" do
    now = Time.utc
    token = JoobQUI::Licensing::ProToken.mint(
      subject: "org-123", type: JoobQUI::Licensing::ProToken::Type::Trial, tier: "trial", servers: 1,
      issued_at: now, expires_at: now + 1.day, signing_key: key.seed, kid: key.kid)
    header, claims, sig = token.split('.')
    # Flip one byte of the signature.
    flipped = sig.sub(0, sig[0] == 'A' ? 'B' : 'A')
    forged = "#{header}.#{claims}.#{flipped}"
    JoobQUI::Licensing::ProToken.verify?(forged, ring).should be_nil
  end

  it "rejects a token signed by an unknown key (wrong kid / key not in the ring)" do
    other_key, _ = ProTokenSpec.keypair("other-kid")
    now = Time.utc
    token = JoobQUI::Licensing::ProToken.mint(
      subject: "org-123", type: JoobQUI::Licensing::ProToken::Type::Paid, tier: "team", servers: 1,
      issued_at: now, expires_at: now + 1.day, signing_key: other_key.seed, kid: other_key.kid, deployment: "dep-123")
    # `ring` only trusts `key.kid`, so a token signed by `other_key` is not trusted.
    JoobQUI::Licensing::ProToken.verify?(token, ring).should be_nil
  end

  it "does not verify a developer-typed token, which joobq-pro would accept outside production" do
    now = Time.utc
    header = Base64.urlsafe_encode({"alg" => "EdDSA", "typ" => "JWT", "kid" => key.kid}.to_json, padding: false)
    body = Base64.urlsafe_encode({"iss" => "app.joobq.io", "sub" => "org-dev", "typ" => "developer", "tier" => "developer",
                                  "features" => ["*"], "servers" => 1, "iat" => now.to_unix, "exp" => (now + 30.days).to_unix}.to_json, padding: false)
    signature = Base64.urlsafe_encode(JoobQUI::Licensing::Ed25519.sign(key.seed, "#{header}.#{body}".to_slice), padding: false)
    JoobQUI::Licensing::ProToken.verify?("#{header}.#{body}.#{signature}", ring).should be_nil
  end

  it "binds a paid token to its deployment (dep) and refuses to mint one without it" do
    now = Time.utc
    token = JoobQUI::Licensing::ProIssuer.new(key).mint_paid(subject: "org-p", deployment: "dep-p", tier: "team", servers: 1,
      paid_until: now + 30.days, ttl_days: 30, grace_days: 7, now: now).not_nil!
    JoobQUI::Licensing::ProToken.verify?(token, ring).not_nil!.deployment.should eq("dep-p")
    expect_raises(JoobQUI::Licensing::ProToken::Error, "invalid_pro_deployment") do
      JoobQUI::Licensing::ProToken.mint(subject: "org-p", type: JoobQUI::Licensing::ProToken::Type::Paid, tier: "team",
        servers: 1, issued_at: now, expires_at: now + 1.day, signing_key: key.seed, kid: key.kid)
    end
  end

  it "refuses to mint a trial longer than 14 days" do
    now = Time.utc
    expect_raises(JoobQUI::Licensing::ProToken::Error) do
      JoobQUI::Licensing::ProToken.mint(
        subject: "org-x", type: JoobQUI::Licensing::ProToken::Type::Trial, tier: "trial", servers: 1,
        issued_at: now, expires_at: now + 15.days, signing_key: key.seed, kid: key.kid)
    end
  end

  it "caps a paid token's exp at paid_until + grace when the TTL would run past it" do
    now = Time.utc
    issuer = JoobQUI::Licensing::ProIssuer.new(key)
    paid_until = now + 2.days
    token = issuer.mint_paid(subject: "org-cap", deployment: "dep-cap", tier: "team", servers: 3, paid_until: paid_until, ttl_days: 30, grace_days: 7, now: now).not_nil!
    claims = JoobQUI::Licensing::ProToken.verify?(token, ring).not_nil!
    cap = paid_until + 7.days
    claims.expires_at.should be_close(cap, 2.seconds)
  end

  it "uses the TTL when it is shorter than paid_until + grace" do
    now = Time.utc
    issuer = JoobQUI::Licensing::ProIssuer.new(key)
    token = issuer.mint_paid(subject: "org-s", deployment: "dep-s", tier: "team", servers: 3, paid_until: now + 365.days, ttl_days: 5, grace_days: 7, now: now).not_nil!
    claims = JoobQUI::Licensing::ProToken.verify?(token, ring).not_nil!
    ((claims.expires_at - now).total_days).round.should eq(5)
  end

  it "mints nothing once paid_until + grace is already in the past" do
    now = Time.utc
    issuer = JoobQUI::Licensing::ProIssuer.new(key)
    issuer.mint_paid(subject: "org-old", deployment: "dep-old", tier: "team", servers: 1, paid_until: now - 30.days, ttl_days: 30, grace_days: 7, now: now).should be_nil
  end

  it "exposes the embedded joobq-pro verification key by kid" do
    JoobQUI::Licensing::ProTrustedKeys.resolve.has_key?("joobq-pro-2026-11").should be_true
  end
end

describe JoobQUI::Licensing::ProSigningKey do
  it "loads an Ed25519 PKCS#8 PEM and signs a verifiable token" do
    seed = Random::Secure.random_bytes(32)
    # Rebuild the PKCS#8 PEM from the seed to exercise the loader.
    io = IO::Memory.new
    io.write(JoobQUI::Licensing::Ed25519::PKCS8_PREFIX)
    io.write(seed)
    pem = "-----BEGIN PRIVATE KEY-----\n#{Base64.strict_encode(io.to_slice)}\n-----END PRIVATE KEY-----\n"
    env = {"JOOBQ_PRO_LICENSE_SIGNING_KEY" => pem, "JOOBQ_PRO_LICENSE_SIGNING_KID" => "loader-kid"}
    loaded = JoobQUI::Licensing::ProSigningKey.resolve(env).not_nil!
    loaded.kid.should eq("loader-kid")
    loaded.seed.should eq(seed)
  end

  it "returns nil when no signing key is set (dev/test), but refuses to mint in production" do
    JoobQUI::Licensing::ProSigningKey.resolve({} of String => String).should be_nil
    expect_raises(JoobQUI::Licensing::ProToken::Error) do
      JoobQUI::Licensing::ProSigningKey.require!({"CRYSTAL_ENV" => "production"})
    end
  end
end
