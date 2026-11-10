# Prints a JoobQ Pro key for a local or CI stack, with the public key that verifies it, as JSON:
#   {"kid": "...", "public_keys": {"<kid>": "<base64url>"}, "token": "<paid Pro key>"}
#
# The key pair is made here and thrown away: nothing is read from a portal and no secret is needed. A development or
# CI build (never a release build) trusts `public_keys` when they are given as JOOBQ_PRO_PUBLIC_KEYS, and then runs on
# `token` given as JOOBQ_PRO_LICENSE. script/e2e and script/sdk-conformance use it for their workflow scenarios.
#
#   crystal run script/fixtures/mint_pro_key.cr
require "json"
require "openssl_ext"
require "../../src/services/api/sso/jose"
require "../../src/services/licensing/pro_crypto"
require "../../src/services/licensing/pro_token"

kid = "joobq-pro-local-#{Random::Secure.hex(4)}"
seed = Random::Secure.random_bytes(32)
public_key = Base64.urlsafe_encode(JoobQUI::Licensing::Ed25519.public_key_for(seed), padding: false)
token = JoobQUI::Licensing::ProToken.mint(subject: "org_local", type: JoobQUI::Licensing::ProToken::Type::Paid,
  tier: "enterprise", servers: 100, issued_at: Time.utc, expires_at: Time.utc + 30.days, signing_key: seed, kid: kid,
  deployment: "local-deployment")
puts({kid: kid, public_keys: {kid => public_key}, token: token}.to_json)
