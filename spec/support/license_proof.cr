require "../../src/services/licensing/proof"

# Publicly committed test-only RSA material. No production signing key is here.
module LicenseProofFixture
  PRIVATE = {{ read_file("#{__DIR__}/../fixtures/license_test_private.pem") }}
  PUBLIC  = {{ read_file("#{__DIR__}/../fixtures/license_test_public_keys.json") }}

  def self.signer(origin : String = "https://issuer.example")
    JoobQUI::Licensing::ProofSigner.new("test-only", PRIVATE, origin)
  end

  def self.verifier
    JoobQUI::Licensing::ProofVerifier.new(PUBLIC)
  end
end
