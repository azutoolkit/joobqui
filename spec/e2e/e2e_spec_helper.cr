require "spec"
require "json"
require "openssl"
require "openssl/hmac"
require "base64"
require "digest/sha256"
require "uuid"
require "http/server"
require "http/client"
require "azu/testing"
require "../../src/joobqui"

module JoobQUI::E2E
  # RSA Keypair management for E2E licensing specs
  class KeyPair
    getter private_key : OpenSSL::PKey::RSA
    getter public_key : OpenSSL::PKey::RSA
    getter key_id : String = "e2e_key_1"

    @@instance : KeyPair?

    def self.instance : KeyPair
      @@instance ||= new
    end

    def initialize
      @private_key = OpenSSL::PKey::RSA.new(2048)
      @public_key = @private_key.public_key
    end

    def jwks : JSON::Any
      # Minimal JWKS structure for Authly / Jose verification
      JSON.parse({
        keys: [
          {
            kty: "RSA",
            use: "sig",
            alg: "RS256",
            kid: @key_id,
            n:   Base64.urlsafe_encode(@public_key.to_pem.to_slice, padding: false),
            e:   "AQAB",
          },
        ],
      }.to_json)
    end
  end

  # Smart License Token Claims struct matching PROJECT.md interface contract
  struct SmartTokenClaims
    include JSON::Serializable

    getter iss : String
    getter org : String
    getter cid : String
    getter origin : String
    getter tier : String
    getter max_users : Int32
    getter max_deployments : Int32
    getter sso_allowed : Bool
    getter iat : Int64
    getter exp : Int64

    def initialize(
      @iss : String,
      @org : String,
      @cid : String,
      @origin : String,
      @tier : String = "starter",
      @max_users : Int32 = 5,
      @max_deployments : Int32 = 1,
      @sso_allowed : Bool = false,
      @iat : Int64 = Time.utc.to_unix,
      @exp : Int64 = (Time.utc + 30.days).to_unix,
    )
    end

    def copy_with(
      iss : String = @iss,
      org : String = @org,
      cid : String = @cid,
      origin : String = @origin,
      tier : String = @tier,
      max_users : Int32 = @max_users,
      max_deployments : Int32 = @max_deployments,
      sso_allowed : Bool = @sso_allowed,
      iat : Int64 = @iat,
      exp : Int64 = @exp,
    ) : SmartTokenClaims
      SmartTokenClaims.new(iss, org, cid, origin, tier, max_users, max_deployments, sso_allowed, iat, exp)
    end
  end

  # Smart License Token representation: jq_lic_<jwt>.<secret>
  class SmartToken
    getter claims : SmartTokenClaims
    getter secret : String
    getter jwt_token : String
    getter raw_token : String

    def initialize(@claims : SmartTokenClaims, @secret : String, @jwt_token : String, @raw_token : String)
    end

    # Serializer/Minter
    def self.mint(claims : SmartTokenClaims, secret : String, keypair : KeyPair = KeyPair.instance) : SmartToken
      raise ArgumentError.new("Secret must be 64-hex characters") unless /\A[0-9a-f]{64}\z/.matches?(secret)

      header = {
        alg: "RS256",
        typ: "JWT",
        kid: keypair.key_id,
      }
      encoded_header = Base64.urlsafe_encode(header.to_json, padding: false)
      encoded_payload = Base64.urlsafe_encode(claims.to_json, padding: false)
      signing_input = "#{encoded_header}.#{encoded_payload}"

      # Sign with SHA256 and RSA private key
      digest = Digest::SHA256.digest(signing_input)
      signature = keypair.private_key.sign(OpenSSL::Digest.new("SHA256"), signing_input.to_slice)
      encoded_sig = Base64.urlsafe_encode(signature, padding: false)

      jwt = "#{encoded_header}.#{encoded_payload}.#{encoded_sig}"
      raw = "jq_lic_#{jwt}.#{secret}"

      new(claims, secret, jwt, raw)
    end

    # Parser
    def self.parse(raw : String, keypair : KeyPair? = KeyPair.instance) : SmartToken?
      return nil unless raw.starts_with?("jq_lic_")
      trimmed = raw.byte_slice(7)
      parts = trimmed.split('.')
      # JWT has 3 parts (header, payload, sig), plus 4th part is 64-hex secret
      return nil unless parts.size == 4

      jwt = "#{parts[0]}.#{parts[1]}.#{parts[2]}"
      secret = parts[3]
      return nil unless /\A[0-9a-f]{64}\z/.matches?(secret)

      # Decode payload
      payload_json = Base64.decode_string(parts[1].tr("-_", "+/") + "=" * ((4 - parts[1].size % 4) % 4))
      claims = SmartTokenClaims.from_json(payload_json)

      # Verify signature if keypair is supplied
      if kp = keypair
        signing_input = "#{parts[0]}.#{parts[1]}"
        sig_bytes = Base64.decode(parts[2].tr("-_", "+/") + "=" * ((4 - parts[2].size % 4) % 4))
        verified = kp.public_key.verify(OpenSSL::Digest.new("SHA256"), sig_bytes, signing_input.to_slice)
        return nil unless verified
      end

      new(claims, secret, jwt, raw)
    rescue
      nil
    end
  end

  # Mock DeploymentVerifier implementing self-hosted verification loop & grace window
  class MockDeploymentVerifier
    property eligible : Bool = true
    property status : String = "active"
    property tier : String = "starter"
    property max_users : Int32 = 5
    property max_deployments : Int32 = 1
    property sso_allowed : Bool = false
    property paid_until : Time? = Time.utc + 30.days
    property source : String = "env"
    property active_token : SmartToken?
    property last_successful_heartbeat : Time? = Time.utc
    property grace_period_hours : Int32 = 24
    property network_online : Bool = true

    def initialize(@tier = "starter", @max_users = 5, @sso_allowed = false)
    end

    def configure_from_token(token : SmartToken, src : String = "env")
      @active_token = token
      @tier = token.claims.tier
      @max_users = token.claims.max_users
      @sso_allowed = token.claims.sso_allowed
      @paid_until = Time.unix(token.claims.exp)
      @source = src
      @eligible = token.claims.exp > Time.utc.to_unix
      @status = @eligible ? "active" : "expired"
    end

    def eligible? : Bool
      # If online and active
      return false if @status == "disabled" || @status == "unpaid"

      # Check paid_until
      if pu = @paid_until
        return false if pu <= Time.utc
      end

      # Check grace window if offline
      if !@network_online
        if last_hb = @last_successful_heartbeat
          if Time.utc - last_hb > @grace_period_hours.hours
            return false
          end
        else
          return false
        end
      end

      @eligible
    end

    def sso_allowed? : Bool
      eligible? && @sso_allowed
    end

    # Heartbeat simulator
    def heartbeat!(active_users : Int32, version : String = "0.1.0", control_plane : MockControlPlane? = nil) : Bool
      unless @network_online
        return eligible?
      end

      if cp = control_plane
        token = @active_token
        return false unless token
        res = cp.handle_heartbeat(token.claims.cid, token.secret, token.claims.origin, active_users, version)
        if res[:status_code] == 200
          @last_successful_heartbeat = Time.utc
          body = JSON.parse(res[:body])
          @eligible = body["eligible"].as_bool
          @status = body["status"].as_s
          @tier = body["tier"].as_s
          @max_users = body["max_users"].as_i
          @sso_allowed = body["sso_allowed"].as_bool
          @paid_until = Time.parse_iso8601(body["paid_until"].as_s)
          if new_key = body["license_key"]?.try(&.as_s?)
            if renewed = SmartToken.parse(new_key)
              @active_token = renewed
            end
          end
          true
        else
          @eligible = false
          @status = res[:status_code] == 403 ? "disabled" : "unpaid"
          false
        end
      else
        @last_successful_heartbeat = Time.utc
        true
      end
    end
  end

  # Mock Control Plane Portal & Heartbeat Service
  class MockControlPlane
    property deployments = {} of String => Hash(String, JSON::Any)
    property organizations = {} of String => Hash(String, JSON::Any)
    property secrets = {} of String => String
    property keypair : KeyPair = KeyPair.instance

    def initialize
    end

    def register_organization(id : String, name : String, tier : String = "starter", max_users : Int32 = 5, max_deployments : Int32 = 1, sso_allowed : Bool = false)
      @organizations[id] = {
        "id"              => JSON::Any.new(id),
        "name"            => JSON::Any.new(name),
        "tier"            => JSON::Any.new(tier),
        "max_users"       => JSON::Any.new(max_users.to_i64),
        "max_deployments" => JSON::Any.new(max_deployments.to_i64),
        "sso_allowed"     => JSON::Any.new(sso_allowed),
        "status"          => JSON::Any.new("active"),
        "paid_until"      => JSON::Any.new((Time.utc + 30.days).to_rfc3339),
      }
    end

    def register_deployment(org_id : String, deployment_id : String, origin : String) : SmartToken
      secret = Random::Secure.hex(32)
      @secrets[deployment_id] = secret
      org = @organizations[org_id]? || raise "Organization not found"

      claims = SmartTokenClaims.new(
        iss: "https://control.joobqui.internal",
        org: org_id,
        cid: deployment_id,
        origin: origin,
        tier: org["tier"].as_s,
        max_users: org["max_users"].as_i,
        max_deployments: org["max_deployments"].as_i,
        sso_allowed: org["sso_allowed"].as_bool,
        iat: Time.utc.to_unix,
        exp: (Time.utc + 30.days).to_unix
      )
      token = SmartToken.mint(claims, secret, @keypair)

      @deployments[deployment_id] = {
        "id"                => JSON::Any.new(deployment_id),
        "organization_id"   => JSON::Any.new(org_id),
        "origin"            => JSON::Any.new(origin),
        "status"            => JSON::Any.new("active"),
        "disabled"          => JSON::Any.new(false),
        "last_heartbeat_at" => JSON::Any.new(nil),
        "reported_users"    => JSON::Any.new(0_i64),
        "reported_version"  => JSON::Any.new(""),
      }
      token
    end

    def handle_heartbeat(deployment_id : String, secret : String, origin : String, active_users : Int32, version : String) : NamedTuple(status_code: Int32, body: String)
      dep = @deployments[deployment_id]?
      return {status_code: 401, body: %({"error":{"code":"unauthorized","message":"Deployment not found"}})} unless dep

      expected_secret = @secrets[deployment_id]?
      return {status_code: 401, body: %({"error":{"code":"unauthorized","message":"Invalid secret"}})} unless expected_secret && Crypto::Subtle.constant_time_compare(expected_secret, secret)

      if dep["disabled"].as_bool
        return {status_code: 403, body: %({"error":{"code":"deployment_disabled","message":"Deployment is disabled"}})}
      end

      org_id = dep["organization_id"].as_s
      org = @organizations[org_id]?
      return {status_code: 402, body: %({"error":{"code":"subscription_unpaid","message":"Subscription unpaid"}})} unless org && org["status"].as_s == "active"

      # Update telemetry
      dep["last_heartbeat_at"] = JSON::Any.new(Time.utc.to_rfc3339)
      dep["reported_users"] = JSON::Any.new(active_users.to_i64)
      dep["reported_version"] = JSON::Any.new(version)

      # Mint renewed token
      claims = SmartTokenClaims.new(
        iss: "https://control.joobqui.internal",
        org: org_id,
        cid: deployment_id,
        origin: origin,
        tier: org["tier"].as_s,
        max_users: org["max_users"].as_i,
        max_deployments: org["max_deployments"].as_i,
        sso_allowed: org["sso_allowed"].as_bool,
        iat: Time.utc.to_unix,
        exp: (Time.utc + 30.days).to_unix
      )
      renewed_token = SmartToken.mint(claims, secret, @keypair)

      resp = {
        eligible:        true,
        status:          "active",
        tier:            org["tier"].as_s,
        max_users:       org["max_users"].as_i,
        max_deployments: org["max_deployments"].as_i,
        sso_allowed:     org["sso_allowed"].as_bool,
        paid_until:      org["paid_until"].as_s,
        organization_id: org_id,
        deployment_id:   deployment_id,
        license_key:     renewed_token.raw_token,
      }
      {status_code: 200, body: resp.to_json}
    end

    def disable_deployment(deployment_id : String)
      if dep = @deployments[deployment_id]?
        dep["disabled"] = JSON::Any.new(true)
        dep["status"] = JSON::Any.new("disabled")
      end
    end

    def enable_deployment(deployment_id : String)
      if dep = @deployments[deployment_id]?
        dep["disabled"] = JSON::Any.new(false)
        dep["status"] = JSON::Any.new("active")
      end
    end

    def update_organization_tier(org_id : String, tier : String, max_users : Int32, max_deployments : Int32, sso_allowed : Bool)
      if org = @organizations[org_id]?
        org["tier"] = JSON::Any.new(tier)
        org["max_users"] = JSON::Any.new(max_users.to_i64)
        org["max_deployments"] = JSON::Any.new(max_deployments.to_i64)
        org["sso_allowed"] = JSON::Any.new(sso_allowed)
      end
    end
  end

  # In-memory Redis simulation for active license auto-renewal testing
  class MockRedis
    property data = {} of String => String

    def get(key : String) : String?
      @data[key]?
    end

    def set(key : String, value : String) : String
      @data[key] = value
    end

    def del(key : String) : Int32
      @data.delete(key) ? 1 : 0
    end

    def exists(key : String) : Int32
      @data.has_key?(key) ? 1 : 0
    end

    def flushdb
      @data.clear
    end
  end

  # Helper to simulate seat availability check
  def self.check_seat_available!(active_count : Int32, max_users : Int32)
    if max_users > 0 && active_count >= max_users
      raise JoobQUI::AccountService::Error.new("license_user_limit_reached")
    end
  end
end

alias E2E = JoobQUI::E2E
