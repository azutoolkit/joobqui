require "json"
require "base64"
require "openssl/hmac"
require "crypto/subtle"
require "digest/sha256"
require "random/secure"
require "uuid"
require "uuid/json"

module JoobQUI::Operations
  class InvalidGrant < Exception
  end

  struct Claims
    include JSON::Serializable
    getter organization_id : UUID
    getter environment_id : UUID
    getter subject : String
    getter role : String
    getter browser : Bool
    getter expires_at : Int64
    getter nonce : String
    getter method : String
    getter target : String
    getter digest : String

    def initialize(@organization_id, @environment_id, @subject, @role, @browser, @method, @target, body : String, now : Time = Time.utc)
      @expires_at = (now + 30.seconds).to_unix
      @nonce = Random::Secure.hex(16)
      @digest = Digest::SHA256.hexdigest(body)
    end
  end

  abstract class GrantCodec
    abstract def sign(claims : Claims) : String
    abstract def verify(token : String, org : UUID, env : UUID, method : String, target : String, body : String, now : Time = Time.utc) : Claims
  end

  class Grants < GrantCodec
    HEADER = "X-JoobQUI-Operations-Grant"
    @seen = {} of String => Int64
    @lock = Mutex.new

    def initialize(@secret : String)
      raise ArgumentError.new("Operations secret must contain 64 hexadecimal characters") unless /\A[0-9a-f]{64}\z/.matches?(@secret)
    end

    def sign(claims : Claims) : String
      body = Base64.urlsafe_encode(claims.to_json, padding: false)
      "#{body}.#{signature(body)}"
    end

    def verify(token : String, org : UUID, env : UUID, method : String, target : String, body : String, now : Time = Time.utc) : Claims
      raise InvalidGrant.new unless token.bytesize <= 8192
      parts = token.split('.')
      raise InvalidGrant.new unless parts.size == 2 && Crypto::Subtle.constant_time_compare(signature(parts[0]), parts[1])
      claims = Claims.from_json(Base64.decode_string(parts[0]))
      raise InvalidGrant.new unless claims.organization_id == org && claims.environment_id == env && claims.method == method && claims.target == target
      raise InvalidGrant.new unless claims.expires_at > now.to_unix && claims.expires_at <= now.to_unix + 30
      raise InvalidGrant.new unless %w[viewer operator admin].includes?(claims.role) && /\A[a-zA-Z0-9:_-]{1,150}\z/.matches?(claims.subject)
      raise InvalidGrant.new unless Crypto::Subtle.constant_time_compare(claims.digest, Digest::SHA256.hexdigest(body))
      @lock.synchronize do
        @seen.reject! { |_, expires| expires <= now.to_unix }
        raise InvalidGrant.new if @seen.has_key?(claims.nonce) || @seen.size >= 8192
        @seen[claims.nonce] = claims.expires_at
      end
      claims
    rescue Base64::Error | JSON::ParseException | JSON::SerializableError | ArgumentError
      raise InvalidGrant.new
    end

    private def signature(body)
      OpenSSL::HMAC.hexdigest(:sha256, @secret, body)
    end
  end

  # Identity remains in SaaS. The private service exposes operational routes only.
  def self.allowed?(method : String, path : String) : Bool
    return method == "GET" if {"/internal/telemetry", "/metrics"}.includes?(path)
    return false unless path.starts_with?("/api/v1/")
    resource = path.byte_slice(8).split('/').first
    return method == "GET" if {"session", "capabilities", "openapi.json", "license"}.includes?(resource)
    %w[queues jobs dlq workers schedules workflows workflow-definitions workflow-attributes workflow-schedules workflow-scheduler workflow-retention workflow-builds workflow-archive alerts notification-channels telemetry stream export test-job].includes?(resource)
  end
end
