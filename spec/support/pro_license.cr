require "joobq_pro"
require "openssl_ext"
# pro_crypto reuses the JOSE-bound LibCrypto funs for verification, so jose.cr must load first.
require "../../src/services/api/sso/jose"
require "../../src/services/licensing/pro_crypto"
require "../../src/services/licensing/pro_token"

# Makes the whole spec suite run as though this deployment holds a valid JoobQ Pro licence, without any network call
# or committed secret. A throwaway Ed25519 keypair is generated once when the specs start; its public half is trusted
# (`JoobQPro::Licensing.trusted_keys=`) and a paid key signed by it becomes the process licence
# (`JoobQPro::Licensing.key=`). The signer is joobqui's own `JoobQUI::Licensing` crypto (openssl_ext-compatible), so
# this does not pull in joobq-pro's `spec/support/test_license.cr`, whose private OpenSSL `lib` bindings clash with
# openssl_ext at compile time.
#
# This runs at require time, BEFORE `require "../src/joobqui"`, so the licence is in place when the self-hosted
# initializers build their Pro objects (metrics middleware, workflow client, schedules): the specs exercise the
# licensed path. Specs that need the UNLICENSED path reset the licence themselves (see `ProLicense.without`).
module ProLicense
  KID    = "spec-pro-key"
  SEED   = Random::Secure.random_bytes(32)
  PUBLIC = JoobQUI::Licensing::Ed25519.public_key_for(SEED)

  # A paid key. A long lifetime keeps the suite from flaking near an expiry.
  def self.paid(lifetime : Time::Span = 3650.days) : String
    JoobQUI::Licensing::ProToken.mint(subject: "org_spec", type: JoobQUI::Licensing::ProToken::Type::Paid,
      tier: "team", servers: 3, issued_at: Time.utc, expires_at: Time.utc + lifetime, signing_key: SEED, kid: KID,
      deployment: "spec-deployment")
  end

  # Trusts the spec key and runs on a paid key signed by it. Idempotent.
  def self.install : Nil
    JoobQPro::Licensing.trusted_keys = {KID => PUBLIC}
    JoobQPro::Licensing.key = paid
    JoobQPro::Licensing.validate_license!
  end

  # Runs the block on a genuine paid key that expired `ago` (default: past the 7-day grace, so it has lapsed), then
  # restores the spec licence.
  def self.expired(ago : Time::Span = 8.days, & : -> _)
    JoobQPro::Licensing.key = JoobQUI::Licensing::ProToken.mint(subject: "org_spec",
      type: JoobQUI::Licensing::ProToken::Type::Paid, tier: "team", servers: 3, issued_at: Time.utc - ago - 30.days,
      expires_at: Time.utc - ago, signing_key: SEED, kid: KID, deployment: "spec-deployment")
    JoobQPro::Licensing.validate_license!
    yield
  ensure
    install
  end

  # Runs the block with NO valid Pro licence, then restores the spec licence. The trusted keys stay in place, so a
  # token signed by the spec key is still verifiable; only the process key is cleared, which is the state of a real
  # deployment that has not been given a Pro key.
  def self.without(& : -> _)
    JoobQPro::Licensing.key = nil
    JoobQPro::Licensing.validate_license!
    yield
  ensure
    install
  end
end

ProLicense.install
