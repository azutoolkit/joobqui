require "json"
require "base64"
require "./pro_crypto"
require "./trusted_keys"

module JoobQUI::Licensing
  # The JoobQ Pro entitlement token: a second, independent token the control plane mints alongside the RS256
  # licence smart token. It is a compact JWT signed with EdDSA over Ed25519, verified OFFLINE by self-hosted and by
  # joobq-pro 0.8 (servers and workers built before JoobQ 0.9.0) against embedded public keys. From 0.9.0 JoobQ Pro
  # has no licence check, and a server only stores the token and passes it on to such workers. This module both mints
  # it (portal) and verifies it (self-hosted, before storing a renewed token) — the wire format is pinned to what
  # joobq-pro 0.8's `LicenseValidator` accepts, so a single portal issues keys both verifiers trust.
  module ProToken
    ISSUER          = "app.joobq.io"
    ALGORITHM       = "EdDSA"
    TOKEN_TYPE      = "JWT"
    HEADER_FIELDS   = {"alg", "typ", "kid"}
    MAX_TOKEN_BYTES = 4096
    TRIAL_LIFETIME  = 14.days
    CLOCK_SKEW      = 5.minutes
    KID_FORMAT      = /\A[A-Za-z0-9._-]{1,64}\z/
    SEGMENT         = /\A[A-Za-z0-9_-]+\z/

    # Raised when a token cannot be minted or verified; carries an HTTP status for the API layer.
    class Error < Exception
      getter http_status : Int32

      def initialize(message : String, @http_status : Int32 = 503)
        super(message)
      end
    end

    # There is no free developer type: a token whose `typ` is anything else (joobq-pro's `developer` included) is not
    # a Pro token this server accepts.
    enum Type
      Paid
      Trial

      def wire : String
        to_s.downcase
      end

      def self.from_wire?(value : String?) : Type?
        case value
        when "paid"  then Paid
        when "trial" then Trial
        else              nil
        end
      end
    end

    # A verified Pro token's claims.
    struct Claims
      getter kid : String
      getter subject : String
      getter type : Type
      getter tier : String
      getter features : Array(String)
      getter servers : Int32
      getter issued_at : Time
      getter expires_at : Time
      # The deployment a paid token was issued to (`dep`); a trial token names only its organization (`sub`).
      getter deployment : String?

      def initialize(@kid, @subject, @type, @tier, @features, @servers, @issued_at, @expires_at, @deployment = nil)
      end

      def expired?(now : Time = Time.utc) : Bool
        now >= @expires_at
      end
    end

    # Mints a Pro token. `signing_key` is the raw 32-byte Ed25519 seed; `kid` names the embedded public half.
    # Fails closed: `ProSigningKey.resolve` raises in production when the key is absent, so an unsigned or forged
    # token is never produced.
    def self.mint(
      subject : String,
      type : Type,
      tier : String,
      servers : Int32,
      issued_at : Time,
      expires_at : Time,
      signing_key : Bytes,
      kid : String,
      features : Array(String) = ["*"],
      deployment : String? = nil,
    ) : String
      raise Error.new("invalid_pro_subject", 422) unless (1..256).includes?(subject.bytesize)
      raise Error.new("invalid_pro_tier", 422) unless (1..64).includes?(tier.bytesize)
      raise Error.new("invalid_pro_servers", 422) unless (1..Int32::MAX).includes?(servers)
      raise Error.new("invalid_pro_kid", 422) unless kid.matches?(KID_FORMAT)
      raise Error.new("invalid_pro_lifetime", 422) unless expires_at > issued_at
      raise Error.new("invalid_pro_deployment", 422) if type.paid? && !deployment.try { |d| (1..64).includes?(d.bytesize) }
      if type.trial? && expires_at - issued_at > TRIAL_LIFETIME
        raise Error.new("trial_lifetime_exceeded", 422)
      end

      header = {"alg" => ALGORITHM, "typ" => TOKEN_TYPE, "kid" => kid}
      claims = {
        "iss"      => ISSUER,
        "sub"      => subject,
        "typ"      => type.wire,
        "tier"     => tier,
        "features" => features,
        "servers"  => servers,
        "iat"      => issued_at.to_unix,
        "exp"      => expires_at.to_unix,
      } of String => String | Int64 | Int32 | Array(String)
      deployment.try { |d| claims["dep"] = d }
      header_b64 = b64url(header.to_json.to_slice)
      claims_b64 = b64url(claims.to_json.to_slice)
      signing_input = "#{header_b64}.#{claims_b64}"
      signature = Ed25519.sign(signing_key, signing_input.to_slice)
      "#{signing_input}.#{b64url(signature)}"
    rescue ex : Ed25519::KeyError
      raise Error.new("pro_signing_failed", 503)
    end

    # Verifies a token's signature and claim shape against `keys` (raw ed25519 public keys by kid). Returns the
    # claims, or nil when the token is not a Pro token this portal signed. Does not look at the clock or the
    # environment (callers apply expiry/grace); mirrors joobq-pro 0.8's `LicenseValidator.decode`.
    def self.verify?(raw : String?, keys : Hash(String, Bytes)) : Claims?
      return nil if raw.nil?
      token = raw.strip
      return nil if token.empty? || token.bytesize > MAX_TOKEN_BYTES
      parts = token.split('.')
      return nil unless parts.size == 3
      header_b64, claims_b64, signature_b64 = parts

      header = object(header_b64) || return nil
      return nil unless (header.keys - HEADER_FIELDS.to_a).empty?
      return nil unless header["alg"]?.try(&.as_s?) == ALGORITHM
      return nil unless header["typ"]?.try(&.as_s?) == TOKEN_TYPE
      kid = header["kid"]?.try(&.as_s?)
      return nil unless kid && kid.matches?(KID_FORMAT)
      public_key = keys[kid]? || return nil

      signature = segment(signature_b64) || return nil
      return nil unless Ed25519.verify(public_key, "#{header_b64}.#{claims_b64}".to_slice, signature)

      claims = object(claims_b64) || return nil
      build_claims(kid, claims)
    rescue
      nil
    end

    private def self.build_claims(kid : String, claims : Hash(String, JSON::Any)) : Claims?
      return nil unless claims["iss"]?.try(&.as_s?) == ISSUER
      subject = string(claims, "sub", 256) || return nil
      type = Type.from_wire?(claims["typ"]?.try(&.as_s?)) || return nil
      tier = string(claims, "tier", 64) || return nil
      features = claims["features"]?.try(&.as_a?).try(&.map { |f| f.as_s? || "" })
      return nil if features.nil? || features.empty? || features.any? { |f| f.empty? || f.bytesize > 64 }
      servers = claims["servers"]?.try(&.as_i64?)
      return nil unless servers && 1 <= servers <= Int32::MAX
      iat = time(claims, "iat") || return nil
      exp = time(claims, "exp") || return nil
      return nil unless exp > iat
      return nil if type.trial? && exp - iat > TRIAL_LIFETIME
      deployment = claims.has_key?("dep") ? (string(claims, "dep", 64) || return nil) : nil
      Claims.new(kid: kid, subject: subject, type: type, tier: tier, features: features, servers: servers.to_i32, issued_at: iat, expires_at: exp,
        deployment: deployment)
    end

    private def self.string(claims : Hash(String, JSON::Any), name : String, max : Int32) : String?
      value = claims[name]?.try(&.as_s?)
      return nil unless value && 1 <= value.bytesize <= max
      value
    end

    private def self.time(claims : Hash(String, JSON::Any), name : String) : Time?
      seconds = claims[name]?.try(&.as_i64?)
      return nil unless seconds && 0 <= seconds <= 253_402_300_799
      Time.unix(seconds)
    end

    private def self.object(encoded : String) : Hash(String, JSON::Any)?
      bytes = segment(encoded) || return nil
      JSON.parse(String.new(bytes)).as_h?
    rescue JSON::ParseException
      nil
    end

    # Unpadded, canonical base64url (RFC 7515).
    private def self.segment(encoded : String) : Bytes?
      return nil unless encoded.matches?(SEGMENT) && encoded.size % 4 != 1
      bytes = Base64.decode(encoded)
      return nil unless Base64.urlsafe_encode(bytes, padding: false) == encoded
      bytes
    rescue Base64::Error
      nil
    end

    private def self.b64url(bytes : Bytes) : String
      Base64.urlsafe_encode(bytes, padding: false)
    end
  end

  # The embedded Ed25519 public keys Pro tokens are verified against, by `kid`. Must match joobq-pro 0.8's
  # `Licensing::PUBLIC_KEYS`, so a token the portal signs verifies in a worker built before 0.9.0 too. The environment override
  # (`JOOBQ_PRO_PUBLIC_KEYS`, JSON `{kid => base64url}`) is read only where `TrustedKeys::OVERRIDE_ALLOWED` (not by a
  # release build).
  #
  # `joobq-pro-prod-1` is the portal's Pro signing key: its private half is the portal's
  # `JOOBQ_PRO_LICENSE_SIGNING_KEY_FILE`. The development key that stood here before (`joobq-pro-2026-11`) is gone from
  # both lists: its private half is held outside the portal, so anything it signed must not be accepted.
  module ProTrustedKeys
    BAKED = {
      "joobq-pro-prod-1" => "wwPv2GLqAz1lMG0NOPggbxNERkKVifWBB8kWrm0Cxxw",
    }

    MAX_KEYS = 16

    # Raw ed25519 public keys by kid, from the env override when present, else the baked set.
    def self.resolve(env = ENV, override_allowed : Bool = TrustedKeys::OVERRIDE_ALLOWED) : Hash(String, Bytes)
      decode((override_allowed ? from_env(env) : nil) || BAKED)
    end

    def self.ignored_override?(env = ENV, override_allowed : Bool = TrustedKeys::OVERRIDE_ALLOWED) : Bool
      !override_allowed && !env["JOOBQ_PRO_PUBLIC_KEYS"]?.try(&.strip.presence).nil?
    end

    def self.from_env(env = ENV) : Hash(String, String)?
      text = env["JOOBQ_PRO_PUBLIC_KEYS"]?.try(&.strip.presence)
      return nil unless text
      keys = Hash(String, String).from_json(text)
      raise ProToken::Error.new("invalid_pro_public_keys", 503) unless (1..MAX_KEYS).includes?(keys.size)
      keys.each_key { |kid| raise ProToken::Error.new("invalid_pro_public_keys", 503) unless kid.matches?(ProToken::KID_FORMAT) }
      keys
    rescue JSON::ParseException
      raise ProToken::Error.new("invalid_pro_public_keys", 503)
    end

    private def self.decode(encoded : Hash(String, String)) : Hash(String, Bytes)
      keys = {} of String => Bytes
      encoded.each do |kid, value|
        bytes = Ed25519.public_key_bytes(value) rescue next
        keys[kid] = bytes if bytes.size == Ed25519::PUBLIC_KEY_SIZE
      end
      keys
    end
  end

  # Loads the portal's Ed25519 Pro signing key (raw 32-byte seed) with its kid.
  #   - `JOOBQ_PRO_LICENSE_SIGNING_KEY` / `_FILE` — PKCS#8 PEM private key.
  #   - `JOOBQ_PRO_LICENSE_SIGNING_KID`          — the kid naming its public half (default `joobq-pro-prod-1`).
  # Fails closed: when the key is absent, `resolve` returns nil, so the issuer mints nothing. `require!` raises in
  # production, so a misconfigured portal refuses to mint rather than minting an unsigned/forged token.
  module ProSigningKey
    DEFAULT_KID = "joobq-pro-prod-1"

    record Key, seed : Bytes, kid : String

    def self.resolve(env = ENV) : Key?
      value, file = env["JOOBQ_PRO_LICENSE_SIGNING_KEY"]?.try(&.strip.presence), env["JOOBQ_PRO_LICENSE_SIGNING_KEY_FILE"]?.try(&.strip.presence)
      raise ProToken::Error.new("ambiguous_pro_signing_key", 503) if value && file
      pem = if file
              begin
                File.read(file)
              rescue IO::Error
                raise ProToken::Error.new("unreadable_pro_signing_key", 503)
              end
            else
              value
            end
      return nil if pem.nil?
      seed = begin
        Ed25519.private_key_seed(pem)
      rescue Ed25519::KeyError
        raise ProToken::Error.new("invalid_pro_signing_key", 503)
      end
      kid = env["JOOBQ_PRO_LICENSE_SIGNING_KID"]?.try(&.strip.presence) || DEFAULT_KID
      raise ProToken::Error.new("invalid_pro_signing_kid", 503) unless kid.matches?(ProToken::KID_FORMAT)
      Key.new(seed, kid)
    end

    # The signing key, or a hard failure in production when it is missing/invalid.
    def self.require!(env = ENV) : Key?
      key = resolve(env)
      if key.nil? && production?(env)
        raise ProToken::Error.new("pro_signing_key_required", 503)
      end
      key
    end

    def self.production?(env = ENV) : Bool
      {env["CRYSTAL_ENV"]?, env["JOOBQ_ENV"]?}.any? { |v| v.try(&.strip.downcase) == "production" }
    end
  end
end
