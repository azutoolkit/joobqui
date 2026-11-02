require "openssl"
require "base64"
require "digest/sha256"
require "crypto/subtle"
require "./contracts"
require "../../control_plane/bounded_json"

require "authly"

module JoobQUI::Licensing
  # Share the JWT dependency's OpenSSL bindings without sharing license keys.
  class RSAKey
    @key : OpenSSL::PKey::RSA

    def initialize(pem : String, private_key : Bool = false)
      @key = RSAKey.parse(pem, private_key)
    end

    def self.parse(pem : String, private_key : Bool) : OpenSSL::PKey::RSA
      raise Failure.new(503, "invalid_license_signing_key") unless (100..16384).includes?(pem.bytesize)
      raise Failure.new(503, "invalid_license_signing_key") if pem.includes?("ENCRYPTED")
      unless private_key
        raise Failure.new(503, "invalid_license_trust") unless /\A-----BEGIN PUBLIC KEY-----\r?\n[A-Za-z0-9+\/=\r\n]+-----END PUBLIC KEY-----\s*\z/.matches?(pem)
      end
      key = OpenSSL::PKey::RSA.new(pem)
      raise Failure.new(503, "invalid_license_signing_key") if private_key && !key.private?
      jwk = Authly::JWKS::PublicKey.parse(key.public_key.to_pem).to_jwk("RS256")
      modulus = Base64.decode(jwk["n"])
      bits = modulus.size * 8 - modulus.first.leading_zeros_count
      raise Failure.new(503, "invalid_license_signing_key") unless bits >= 2048
      key
    rescue OpenSSL::Error | ArgumentError
      raise Failure.new(503, "invalid_license_signing_key")
    end

    def inspect(io : IO) : Nil
      io << "Licensing::RSAKey([redacted])"
    end

    def sign(input : String) : Bytes
      @key.sign(OpenSSL::Digest.new("SHA256"), input)
    rescue OpenSSL::Error
      raise Failure.new(503, "license_signing_failed")
    end

    def verify(input : String, signature : Bytes) : Bool
      @key.verify(OpenSSL::Digest.new("SHA256"), signature, input)
    rescue OpenSSL::Error
      false
    end
  end

  class ProofSigner
    def initialize(@kid : String, pem : String, origin : String, @live : Bool = true)
      @origin = Licensing.origin(origin)
      raise Failure.new(503, "invalid_signing_key_id") unless /\A[A-Za-z0-9_-]{1,64}\z/.matches?(@kid)
      @key = RSAKey.new(pem, private_key: true)
    end

    def sign(identity : Identity, token : String, nonce : String) : String
      raise Failure.new(422, "invalid_proof_nonce") unless /\A[A-Za-z0-9_-]{43}\z/.matches?(nonce)
      header = Base64.urlsafe_encode({alg: "RS256", typ: "joobqui-license-v1", kid: @kid}.to_json, padding: false)
      now = Time.utc.to_unix
      claims = {version: 1, billing_mode: @live ? "live" : "test", issuer: @origin, nonce: nonce, token_hash: Digest::SHA256.hexdigest(token), identity: identity, issued_at: now, expires_at: Math.min(now + 30, identity.expires_at)}
      payload = Base64.urlsafe_encode(claims.to_json, padding: false)
      input = "#{header}.#{payload}"
      "#{input}.#{Base64.urlsafe_encode(@key.sign(input), padding: false)}"
    end
  end

  class ProofVerifier
    # Only a build-time value is trusted. A runtime environment variable, a key
    # returned by the issuer, or a customer's TLS CA cannot replace this ring.
    EXPECTED_MODE = {% if flag?(:license_test_mode) %} "test" {% else %} "live" {% end %}
    EMBEDDED_KEYS = {{ env("JOOBQUI_LICENSE_PUBLIC_KEYS_BASE64") || "" }}
    @keys = {} of String => RSAKey

    def self.production : ProofVerifier
      raise Failure.new(503, "missing_embedded_license_trust") if EMBEDDED_KEYS.empty?
      new(Base64.decode_string(EMBEDDED_KEYS))
    rescue Base64::Error
      raise Failure.new(503, "invalid_embedded_license_trust")
    end

    def initialize(public_keys_json : String)
      raise Failure.new(503, "invalid_license_trust") if public_keys_json.bytesize > 32768
      keys = JSON.parse(public_keys_json).as_h
      raise Failure.new(503, "invalid_license_trust") unless (1..8).includes?(keys.size)
      keys.each do |kid, pem|
        raise Failure.new(503, "invalid_license_trust") unless /\A[A-Za-z0-9_-]{1,64}\z/.matches?(kid)
        @keys[kid] = RSAKey.new(pem.as_s)
      end
    rescue ex : Failure
      raise ex
    rescue
      raise Failure.new(503, "invalid_license_trust")
    end

    def verify(proof : String, token : String, nonce : String, issuer : String) : Identity
      raise Failure.new(503, "invalid_license_proof") if proof.bytesize > 16384
      parts = proof.split('.', 4)
      raise Failure.new(503, "invalid_license_proof") unless parts.size == 3
      header_text = String.new(decode(parts[0]))
      raise Failure.new(503, "invalid_license_proof") if JoobQUI::ControlPlane::BoundedJSON.depth(header_text) > 4
      header = JSON.parse(header_text)
      raise Failure.new(503, "invalid_license_proof") unless header.as_h.keys.sort == %w[alg kid typ] && header["alg"].as_s == "RS256" && header["typ"].as_s == "joobqui-license-v1"
      key = @keys[header["kid"].as_s]? || raise Failure.new(503, "untrusted_license_signer")
      raise Failure.new(503, "invalid_license_proof") unless key.verify("#{parts[0]}.#{parts[1]}", decode(parts[2]))
      text = String.new(decode(parts[1]))
      raise Failure.new(503, "invalid_license_proof") if JoobQUI::ControlPlane::BoundedJSON.depth(text) > 8
      claims = JSON.parse(text)
      now = Time.utc.to_unix
      valid = claims["version"].as_i == 1 && claims["billing_mode"].as_s == EXPECTED_MODE && claims["issuer"].as_s == issuer && Crypto::Subtle.constant_time_compare(claims["nonce"].as_s, nonce) && Crypto::Subtle.constant_time_compare(claims["token_hash"].as_s, Digest::SHA256.hexdigest(token)) && claims["issued_at"].as_i64 >= now - 35 && claims["issued_at"].as_i64 <= now + 5 && claims["expires_at"].as_i64 > now && claims["expires_at"].as_i64 <= now + 35
      raise Failure.new(503, "invalid_license_proof") unless valid
      Identity.from_json(claims["identity"].to_json)
    rescue ex : Failure
      raise ex
    rescue
      raise Failure.new(503, "invalid_license_proof")
    end

    private def decode(value : String) : Bytes
      raise Failure.new(503, "invalid_license_proof") unless /\A[A-Za-z0-9_-]+\z/.matches?(value) && value.bytesize % 4 != 1
      Base64.decode(value.tr("-_", "+/") + "=" * ((4 - value.size % 4) % 4))
    end
  end
end
