require "http/client"
require "crypto/subtle"
require "../../control_plane/secret_box"
require "./contracts"
require "./proof"

module JoobQUI::Licensing
  class Settings
    getter issuer : String
    getter origin : String
    getter organization_id : UUID
    getter client_id : UUID
    getter secret : String

    def initialize(issuer : String, origin : String, @organization_id, @client_id, @secret)
      @issuer = Licensing.origin(issuer)
      @origin = Licensing.origin(origin)
      raise Failure.new(503, "invalid_license_client_secret") unless /\A[0-9a-f]{64}\z/.matches?(@secret)
    end

    def self.from_env(env = ENV) : Settings
      new(required(env, "JOOBQUI_SAAS_ISSUER"), required(env, "JOOBQUI_PUBLIC_ORIGIN"), UUID.new(required(env, "JOOBQUI_SAAS_ORGANIZATION_ID")), UUID.new(required(env, "JOOBQUI_SAAS_CLIENT_ID")), required(env, "JOOBQUI_SAAS_CLIENT_SECRET"))
    rescue ArgumentError
      raise Failure.new(503, "invalid_license_configuration")
    end

    def self.required(env, name : String) : String
      value, file = env[name]?, env["#{name}_FILE"]?
      raise Failure.new(503, "ambiguous_license_configuration") if value && file
      text = file ? File.read(file).strip : value.to_s
      raise Failure.new(503, "missing_#{name.downcase}") if text.empty?
      text
    rescue IO::Error
      raise Failure.new(503, "unreadable_license_secret")
    end

    def inspect(io : IO) : Nil
      io << "Licensing::Settings([redacted])"
    end

    def callback : String
      "#{origin}/api/v1/saas/callback"
    end
  end

  abstract class LicenseHTTP
    abstract def post(path : String, params : URI::Params) : JSON::Any
  end

  class SaaSHTTP < LicenseHTTP
    @slots = ::Channel(Nil).new(8)

    def initialize(@settings : Settings)
      8.times { @slots.send(nil) }
    end

    def post(path : String, params : URI::Params) : JSON::Any
      acquired = false
      select
      when @slots.receive
        acquired = true
      when timeout(1.second)
        raise Failure.new(503, "license_verification_busy")
      end
      client = HTTP::Client.new(URI.parse(@settings.issuer))
      client.connect_timeout = 3.seconds
      client.read_timeout = 3.seconds
      client.write_timeout = 3.seconds
      headers = HTTP::Headers{"Authorization" => "Basic #{Base64.strict_encode("#{@settings.client_id}:#{@settings.secret}")}", "Content-Type" => "application/x-www-form-urlencoded"}
      result = nil.as(JSON::Any?)
      finished = ::Channel(Nil).new(1)
      expired = false
      spawn do
        select
        when finished.receive
        when timeout(8.seconds)
          expired = true
          client.close
        end
      end
      client.post(path, headers, params.to_s) do |response|
        text = IO::Memory.new
        IO.copy(response.body_io, text, 65537)
        raise Failure.new(503, "license_service_unavailable") unless response.status_code.in?(200..299) && text.size <= 65536
        result = JSON.parse(text.to_s)
      end
      raise Failure.new(503, "remote_deadline_exceeded") if expired
      result.not_nil!
    rescue ex : Failure
      raise ex
    rescue
      raise Failure.new(503, "license_service_unavailable")
    ensure
      finished.try(&.send(nil))
      client.try(&.close)
      @slots.send(nil) if acquired
    end
  end

  class SaaSIdentity < RemoteIdentity
    # Five-second cache bounds revocation latency. Expired entries are never
    # returned after a provider failure, and the cache has a fixed capacity.
    @cache = {} of String => {Identity, Time::Instant}
    @lock = Mutex.new

    def initialize(@settings : Settings, @http : LicenseHTTP, @clock : -> Time::Instant = -> { Time.instant }, @verifier : ProofVerifier = ProofVerifier.production); end

    private def credential?(token : String) : Bool
      /\A[0-9a-f]{64}\z/.matches?(token) || (token.bytesize <= 4096 && /\A[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\z/.matches?(token))
    end

    def exchange(code : String, verifier : String) : String
      result = @http.post("/oauth/token", URI::Params{"grant_type" => "authorization_code", "code" => code, "code_verifier" => verifier, "redirect_uri" => @settings.callback})
      token = result["access_token"].as_s
      raise Failure.new(503, "invalid_license_response") unless credential?(token)
      token
    end

    def identity(token : String) : Identity?
      return nil unless credential?(token)
      hash = Digest::SHA256.hexdigest(token)
      cached = @lock.synchronize { @cache[hash]? }
      if cached && @clock.call - cached[1] < 5.seconds && cached[0].expires_at > Time.utc.to_unix
        return cached[0]
      end
      nonce = Random::Secure.urlsafe_base64(32)
      result = @http.post("/oauth/introspect", URI::Params{"token" => token, "nonce" => nonce})
      unless result["active"].as_bool
        @lock.synchronize { @cache.delete(hash) }
        raise Failure.new(402, "paid_license_required") if result["reason"]?.try(&.as_s?) == "paid_license_required"
        return nil
      end
      identity = @verifier.verify(result["proof"].as_s, token, nonce, @settings.issuer)
      valid = identity.organization_id == @settings.organization_id && identity.deployment_id == @settings.client_id && %w[viewer operator admin].includes?(identity.role) && /\A[0-9]{1,19}\z/.matches?(identity.subject) && identity.expires_at > Time.utc.to_unix && identity.expires_at <= Time.utc.to_unix + 3660 && identity.name.bytesize <= 512
      raise Failure.new(503, "invalid_license_response") unless valid
      @lock.synchronize do
        @cache.delete(@cache.first_key) if @cache.size >= 256 && !@cache.has_key?(hash)
        @cache[hash] = {identity, @clock.call}
      end
      identity
    rescue ex : Failure
      raise ex
    rescue
      raise Failure.new(503, "invalid_license_response")
    end

    def revoke(token : String) : Nil
      @lock.synchronize { @cache.delete(Digest::SHA256.hexdigest(token)) }
      @http.post("/oauth/revoke", URI::Params{"token" => token})
    end
  end

  class LoginState
    @box : JoobQUI::ControlPlane::SecretBox
    @scope : JoobQPro::Tenancy::Scope

    def initialize(@settings : Settings)
      # Instance secret has 256 bits of randomness; this is a separate purpose key.
      key = Digest::SHA256.digest("joobqui-login-state-v1:#{@settings.secret}")
      @box = JoobQUI::ControlPlane::SecretBox.new("instance:#{Base64.strict_encode(key)}")
      @scope = JoobQPro::Tenancy::Scope.new(@settings.organization_id, @settings.client_id)
    end

    def start : {String, String}
      state, verifier = Random::Secure.urlsafe_base64(32), Random::Secure.urlsafe_base64(48)
      sealed = @box.seal({state: state, verifier: verifier, expires: (Time.utc + 5.minutes).to_unix}.to_json, @scope)
      params = URI::Params{"client_id" => @settings.client_id.to_s, "organization_id" => @settings.organization_id.to_s, "redirect_uri" => @settings.callback, "challenge" => Base64.urlsafe_encode(Digest::SHA256.digest(verifier), padding: false), "state" => state}
      {"#{@settings.issuer}/ui/authorize?#{params}", sealed}
    end

    def finish(cookie : String?, state : String?) : String
      raise Failure.new(400, "invalid_login_state") unless cookie && cookie.bytesize <= 4096 && state && state.bytesize <= 128
      value = JSON.parse(@box.open(cookie, @scope))
      valid = Crypto::Subtle.constant_time_compare(value["state"].as_s, state) && value["expires"].as_i64 > Time.utc.to_unix && value["expires"].as_i64 <= Time.utc.to_unix + 300
      raise Failure.new(400, "invalid_login_state") unless valid
      value["verifier"].as_s
    rescue ex : Failure
      raise ex
    rescue
      raise Failure.new(400, "invalid_login_state")
    end
  end
end
