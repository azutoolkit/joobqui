require "base64"
require "crypto/subtle"
require "digest/sha256"
require "json"
require "openssl"

# The few OpenSSL calls needed to check a signature against a public key. Crystal's standard library has no public-key
# API, and a new dependency is not worth it for verifying (never signing) RS256 and ES256.
lib LibCrypto
  fun jose_d2i_pubkey = d2i_PUBKEY(a : Void**, pp : UInt8**, length : Long) : Void*
  fun jose_pkey_free = EVP_PKEY_free(pkey : Void*)
  fun jose_verify_init = EVP_DigestVerifyInit(ctx : EVP_MD_CTX, pctx : Void**, type : EVP_MD, e : Void*, pkey : Void*) : Int32
  fun jose_verify = EVP_DigestVerify(ctx : EVP_MD_CTX, sig : UInt8*, siglen : LibC::SizeT, tbs : UInt8*, tbslen : LibC::SizeT) : Int32
  fun jose_clear_errors = ERR_clear_error
end

module JoobQUI::Api::Sso
  # The token or the key cannot be trusted. `reason` is a short word for the audit log (never text from the token).
  class Rejected < Exception
    getter reason : String

    def initialize(@reason : String, message : String = reason)
      super(message)
    end
  end

  # JSON Web Signature and Token, only as far as signing in needs: public keys from a provider's JWKS, and tokens signed
  # with RS256 or ES256. No other algorithm is accepted, so `none` and the HMAC ones (which turn a public key into a
  # shared secret) cannot be used to forge a token.
  module Jose
    ALGORITHMS = %w[RS256 ES256]
    MAX_TOKEN  = 16_384
    MIN_RSA    =   2048

    def self.decode(text : String) : Bytes
      raise Rejected.new("token") unless text.matches?(/\A[A-Za-z0-9_\-]*\z/) && text.size % 4 != 1

      Base64.decode(text.tr("-_", "+/") + "=" * ((4 - text.size % 4) % 4))
    rescue Base64::Error
      raise Rejected.new("token")
    end

    def self.encode(bytes : Bytes) : String
      Base64.urlsafe_encode(bytes, padding: false)
    end

    # ASN.1 DER, only what an RSA or EC public key and an ECDSA signature need.
    module Der
      def self.write(tag : UInt8, content : Bytes) : Bytes
        io = IO::Memory.new
        io.write_byte(tag)
        size = content.size
        if size < 128
          io.write_byte(size.to_u8)
        elsif size < 256
          io.write_byte(0x81_u8)
          io.write_byte(size.to_u8)
        else
          io.write_byte(0x82_u8)
          io.write_byte((size >> 8).to_u8)
          io.write_byte((size & 0xff).to_u8)
        end
        io.write(content)
        io.to_slice
      end

      def self.sequence(*parts : Bytes) : Bytes
        write(0x30_u8, concat(parts))
      end

      # An unsigned big-endian number as an INTEGER (no redundant zero bytes, a zero byte in front of a high bit).
      def self.uint(bytes : Bytes) : Bytes
        start = 0
        while start < bytes.size - 1 && bytes[start] == 0
          start += 1
        end
        trimmed = bytes[start..]
        trimmed = Bytes.new(1, 0_u8) + trimmed if trimmed.empty? || trimmed[0] >= 0x80
        write(0x02_u8, trimmed)
      end

      def self.bit_string(bytes : Bytes) : Bytes
        write(0x03_u8, Bytes.new(1, 0_u8) + bytes)
      end

      def self.concat(parts : Indexable(Bytes)) : Bytes
        io = IO::Memory.new
        parts.each { |part| io.write(part) }
        io.to_slice
      end

      OID_RSA     = Bytes[0x06, 0x09, 0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x01, 0x01]
      OID_EC      = Bytes[0x06, 0x07, 0x2a, 0x86, 0x48, 0xce, 0x3d, 0x02, 0x01]
      OID_P256    = Bytes[0x06, 0x08, 0x2a, 0x86, 0x48, 0xce, 0x3d, 0x03, 0x01, 0x07]
      NULL_PARAMS = Bytes[0x05, 0x00]
    end

    # A public key from a provider's key set, ready to check signatures.
    class Key
      getter kid : String?
      getter alg : String
      @spki : Bytes

      protected def initialize(@kid : String?, @alg : String, @spki : Bytes)
      end

      # One JSON Web Key; `Rejected` when it is not an RSA key of 2048 bits or more, or a P-256 EC key, or when it says it is
      # not for signing.
      def self.from_jwk(jwk : JSON::Any) : Key
        hash = jwk.as_h? || raise Rejected.new("key")
        raise Rejected.new("key") if (use = hash["use"]?) && use.as_s? != "sig"

        kid = hash["kid"]?.try(&.as_s?)
        case hash["kty"]?.try(&.as_s?)
        when "RSA"
          alg = hash["alg"]?.try(&.as_s?) || "RS256"
          raise Rejected.new("key") unless alg == "RS256"

          modulus = Jose.decode(hash["n"]?.try(&.as_s?) || raise Rejected.new("key"))
          exponent = Jose.decode(hash["e"]?.try(&.as_s?) || raise Rejected.new("key"))
          raise Rejected.new("key") if bits(modulus) < MIN_RSA || exponent.empty? || exponent.size > 4

          body = Der.sequence(Der.uint(modulus), Der.uint(exponent))
          new(kid, alg, Der.sequence(Der.sequence(Der::OID_RSA, Der::NULL_PARAMS), Der.bit_string(body)))
        when "EC"
          alg = hash["alg"]?.try(&.as_s?) || "ES256"
          raise Rejected.new("key") unless alg == "ES256" && hash["crv"]?.try(&.as_s?) == "P-256"

          x = Jose.decode(hash["x"]?.try(&.as_s?) || raise Rejected.new("key"))
          y = Jose.decode(hash["y"]?.try(&.as_s?) || raise Rejected.new("key"))
          raise Rejected.new("key") unless x.size == 32 && y.size == 32

          point = Bytes.new(1, 0x04_u8) + x + y
          new(kid, alg, Der.sequence(Der.sequence(Der::OID_EC, Der::OID_P256), Der.bit_string(point)))
        else
          raise Rejected.new("key")
        end
      end

      private def self.bits(number : Bytes) : Int32
        index = 0
        while index < number.size && number[index] == 0
          index += 1
        end
        return 0 if index == number.size

        (number.size - index) * 8 - number[index].leading_zeros_count.to_i
      end

      # Whether `signature` is this key's signature over `input` with the key's algorithm (SHA-256).
      def verify(input : String, signature : Bytes) : Bool
        sig = if @alg == "ES256"
                return false unless signature.size == 64 # r and s, 32 bytes each, as JOSE writes them

                Der.sequence(Der.uint(signature[0, 32]), Der.uint(signature[32, 32]))
              else
                signature
              end
        pointer = @spki.to_unsafe
        pkey = LibCrypto.jose_d2i_pubkey(nil, pointerof(pointer), @spki.size)
        begin
          return false if pkey.null?

          context = LibCrypto.evp_md_ctx_new
          begin
            return false unless LibCrypto.jose_verify_init(context, nil, LibCrypto.evp_sha256, nil, pkey) == 1

            LibCrypto.jose_verify(context, sig.to_unsafe, sig.size, input.to_unsafe, input.bytesize) == 1
          ensure
            LibCrypto.evp_md_ctx_free(context)
          end
        ensure
          # A failed verification leaves an entry in OpenSSL's per-thread error queue, on every path out, including a key that did not load.
          LibCrypto.jose_pkey_free(pkey) unless pkey.null?
          LibCrypto.jose_clear_errors
        end
      end
    end

    # A compact JWT taken apart but not yet trusted: nothing in it may be used before `Key#verify` accepts `signing_input`.
    struct Token
      getter alg : String
      getter kid : String?
      getter claims : Hash(String, JSON::Any)
      getter signing_input : String
      getter signature : Bytes

      def initialize(@alg : String, @kid : String?, @claims : Hash(String, JSON::Any), @signing_input : String, @signature : Bytes)
      end

      def self.parse(text : String) : Token
        raise Rejected.new("token") if text.bytesize > MAX_TOKEN

        parts = text.split('.', 4)
        raise Rejected.new("token") unless parts.size == 3 && !parts[0].empty? && !parts[1].empty?

        header = JSON.parse(String.new(Jose.decode(parts[0]))).as_h? || raise Rejected.new("token")
        # The algorithm comes from this list, never from what the token asks for: `none` and HS256 are not on it.
        alg = header["alg"]?.try(&.as_s?)
        raise Rejected.new("alg") unless alg && ALGORITHMS.includes?(alg)
        raise Rejected.new("token") if parts[2].empty? # an unsigned token under a real algorithm name
        raise Rejected.new("token") if header.has_key?("crit") || header.has_key?("jku") || header.has_key?("x5u") || header.has_key?("jwk")

        claims = JSON.parse(String.new(Jose.decode(parts[1]))).as_h? || raise Rejected.new("token")
        new(alg, header["kid"]?.try(&.as_s?), claims, "#{parts[0]}.#{parts[1]}", Jose.decode(parts[2]))
      rescue JSON::ParseException | ArgumentError
        raise Rejected.new("token")
      end
    end
  end

  # What a verified ID token says about the person.
  # `groups` is nil when the token has no groups claim at all (an empty list is a claim that says "none").
  record Identity, subject : String, email : String, name : String?, groups : Array(String)?

  # What the token must say for this sign-in.
  record Expected, issuer : String, audience : String, nonce : String, groups_claim : String, access_token : String?

  # The claims of an ID token whose signature has been checked (OpenID Connect Core, section 3.1.3.7).
  module IdToken
    SKEW       =  60
    MAX_GROUPS = 500

    def self.validate(token : Jose::Token, expected : Expected, now : Time = Time.utc) : Identity
      claims = token.claims
      at = now.to_unix

      raise Rejected.new("claims", "issuer") unless claims["iss"]?.try(&.as_s?) == expected.issuer
      audience = claims["aud"]?
      audiences = audience.try(&.as_s?).try { |one| [one] } || audience.try(&.as_a?).try(&.compact_map(&.as_s?)) || [] of String
      raise Rejected.new("claims", "audience") unless audiences.includes?(expected.audience)
      raise Rejected.new("claims", "authorized party") if audiences.size > 1 && claims["azp"]?.try(&.as_s?) != expected.audience
      raise Rejected.new("claims", "authorized party") if (azp = claims["azp"]?) && azp.as_s? != expected.audience

      exp = seconds(claims["exp"]?) || raise Rejected.new("claims", "expiry")
      iat = seconds(claims["iat"]?) || raise Rejected.new("claims", "issued at")
      raise Rejected.new("expired") if exp + SKEW <= at
      raise Rejected.new("claims", "issued in the future") if iat - SKEW > at
      if claims.has_key?("nbf")
        nbf = seconds(claims["nbf"]) || raise Rejected.new("claims", "not before")
        raise Rejected.new("claims", "not yet valid") if nbf - SKEW > at
      end

      nonce = claims["nonce"]?.try(&.as_s?) || ""
      raise Rejected.new("nonce") unless same?(nonce, expected.nonce)

      if at_hash = claims["at_hash"]?
        access = expected.access_token || raise Rejected.new("claims", "at_hash without an access token")
        digest = Digest::SHA256.digest(access)
        raise Rejected.new("claims", "at_hash") unless same?(at_hash.as_s? || "", Jose.encode(digest[0, 16]))
      end

      subject = claims["sub"]?.try(&.as_s?)
      raise Rejected.new("claims", "subject") unless subject && !subject.empty? && subject.bytesize <= 255 && Api.clean(subject, 255) == subject

      verified = claims["email_verified"]?
      raise Rejected.new("unverified") unless verified && (verified.as_bool? == true || verified.as_s? == "true")

      email = claims["email"]?.try(&.as_s?).try(&.strip.downcase)
      raise Rejected.new("claims", "email") unless email && email.size <= 254 && email.matches?(/\A[^@\s]+@[^@\s]+\z/) && Api.clean(email, 254) == email

      name = (claims["preferred_username"]?.try(&.as_s?) || claims["name"]?.try(&.as_s?)).try { |text| Api.clean(text, 100) }
      Identity.new(subject, email, name, groups(claims[expected.groups_claim]?))
    end

    # The seconds since the epoch a date claim holds (some providers write a decimal), or nil.
    private def self.seconds(value : JSON::Any?) : Int64?
      return unless value

      value.as_i64? || value.as_f?.try { |number| number.finite? ? number.floor.to_i64 : nil }
    end

    private def self.groups(value : JSON::Any?) : Array(String)?
      return unless value

      list = value.try(&.as_a?).try(&.compact_map(&.as_s?)) || value.try(&.as_s?).try { |one| [one] } || [] of String
      list.first(MAX_GROUPS).select { |group| group.bytesize <= 256 }
    end

    private def self.same?(given : String, wanted : String) : Bool
      given.bytesize == wanted.bytesize && ::Crypto::Subtle.constant_time_compare(given, wanted)
    end
  end
end
