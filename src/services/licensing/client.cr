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

    def self.dev_bypass?(env = ENV) : Bool
      %w[1 true yes on].includes?(env["JOOBQUI_LICENSE_DEV_BYPASS"]?.try(&.strip.downcase))
    end

    def self.from_env(env = ENV) : Settings
      if dev_bypass?(env) && env["JOOBQUI_SAAS_ISSUER"]?.try(&.strip.presence).nil?
        port = env["PORT"]?.try(&.strip.presence) || "8080"
        origin = env["JOOBQUI_PUBLIC_ORIGIN"]?.try(&.strip.presence) || "https://localhost:#{port}"
        return new(
          origin,
          origin,
          UUID.new("00000000-0000-0000-0000-000000000000"),
          UUID.new("00000000-0000-0000-0000-000000000000"),
          "0" * 64
        )
      end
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

    def get(path : String) : JSON::Any
      JSON.parse({"keys" => Authly::JWKS.new.keys}.to_json)
    end
  end

  class SaaSHTTP < LicenseHTTP
    @slots = ::Channel(Nil).new(8)

    def initialize(@settings : Settings)
      8.times { @slots.send(nil) }
    end

    def get(path : String) : JSON::Any
      request do |client|
        result = nil.as(JSON::Any?)
        client.get(path) do |response|
          text = IO::Memory.new
          IO.copy(response.body_io, text, 65537)
          raise Failure.new(503, "license_service_unavailable") unless response.status_code.in?(200..299) && text.size <= 65536
          result = JSON.parse(text.to_s)
        end
        result.not_nil!
      end
    end

    def post(path : String, params : URI::Params) : JSON::Any
      headers = HTTP::Headers{"Authorization" => "Basic #{Base64.strict_encode("#{@settings.client_id}:#{@settings.secret}")}", "Content-Type" => "application/x-www-form-urlencoded"}
      request do |client|
        result = nil.as(JSON::Any?)
        client.post(path, headers, params.to_s) do |response|
          text = IO::Memory.new
          IO.copy(response.body_io, text, 65537)
          raise Failure.new(503, "license_service_unavailable") unless response.status_code.in?(200..299) && text.size <= 65536
          result = JSON.parse(text.to_s)
        end
        result.not_nil!
      end
    end

    private def request(& : HTTP::Client -> JSON::Any) : JSON::Any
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
      result = yield client
      raise Failure.new(503, "remote_deadline_exceeded") if expired
      result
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

    def initialize(@settings : Settings, @http : LicenseHTTP, @clock : -> Time::Instant = -> { Time.instant }); end

    private def credential?(token : String) : Bool
      /\A[0-9a-f]{64}\z/.matches?(token) || (token.bytesize <= 4096 && /\A[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\z/.matches?(token))
    end

    def verify_jwt(token : String) : Hash(String, JSON::Any)
      jwt = JoobQUI::Api::Sso::Jose::Token.parse(token)
      jwks = @http.get("/.well-known/jwks.json")["keys"].as_a
      keys = jwks.compact_map do |entry|
        key = JoobQUI::Api::Sso::Jose::Key.from_jwk(entry)
        next nil if jwt.kid && key.kid && jwt.kid != key.kid
        next nil unless key.alg == jwt.alg
        key
      rescue JoobQUI::Api::Sso::Rejected
        nil
      end
      raise Failure.new(503, "invalid_license_response") unless keys.any?(&.verify(jwt.signing_input, jwt.signature))
      claims = jwt.claims
      exp = claims["exp"]?.try { |v| v.as_i64? || v.as_f?.try(&.to_i64) } || 0_i64
      valid_claims = claims["iss"]?.try(&.as_s?) == @settings.issuer &&
                     claims["aud"]?.try(&.as_s?) == "#{@settings.issuer}/deployments/#{@settings.client_id}" &&
                     claims["cid"]?.try(&.as_s?) == @settings.client_id.to_s &&
                     claims["purpose"]?.try(&.as_s?) == "deployments/#{@settings.client_id}" &&
                     exp > Time.utc.to_unix
      raise Failure.new(503, "invalid_license_response") unless valid_claims
      claims
    rescue ex : Failure
      raise ex
    rescue
      raise Failure.new(503, "invalid_license_response")
    end

    def exchange(code : String, verifier : String) : String
      result = @http.post("/oauth/token", URI::Params{"grant_type" => "authorization_code", "code" => code, "code_verifier" => verifier, "redirect_uri" => @settings.callback})
      token = result["access_token"].as_s
      raise Failure.new(503, "invalid_license_response") unless credential?(token)
      verify_jwt(token) if token.includes?('.')
      token
    end

    def identity(token : String) : Identity?
      return nil unless credential?(token)
      hash = Digest::SHA256.hexdigest(token)
      cached = @lock.synchronize { @cache[hash]? }
      if cached && @clock.call - cached[1] < 5.seconds && cached[0].expires_at > Time.utc.to_unix
        return cached[0]
      end
      jwt_claims = token.includes?('.') ? verify_jwt(token) : nil
      result = @http.post("/oauth/introspect", URI::Params{"token" => token})
      unless result["active"].as_bool
        @lock.synchronize { @cache.delete(hash) }
        raise Failure.new(402, "paid_license_required") if result["reason"]?.try(&.as_s?) == "paid_license_required"
        return nil
      end
      identity = Identity.from_json(result["identity"].to_json)
      if jwt_claims
        raise Failure.new(503, "invalid_license_response") unless jwt_claims["sub"]?.try(&.as_s?) == "account:#{identity.subject}"
      end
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

  class LicensedAuthenticator < JoobQUI::Api::Authenticator
    def initialize(@identity : RemoteIdentity); end

    def authenticate(context : HTTP::Server::Context) : JoobQUI::Api::Principal?
      if existing = context.principal?.try(&.as?(JoobQUI::Api::Principal))
        return existing
      end
      header = context.request.headers["Authorization"]?.to_s
      cookie = context.request.cookies["joobqui.saas"]?.try(&.value)
      bearer = header.starts_with?("Bearer ")
      return nil unless header.empty? || bearer
      token = bearer ? header.byte_slice(7) : cookie
      return nil unless token
      identity = @identity.identity(token) || return nil
      role = JoobQUI::Api::Role.from_wire?(identity.role) || return nil
      # No local account ID is inferred from an email or a SaaS numeric ID.
      # Authority comes from the current SaaS membership on every cache refresh.
      JoobQUI::Api::Principal.new("saas:#{identity.organization_id}:#{identity.subject}", cookie: !bearer, role: role, alive: -> { alive?(token) })
    end

    private def alive?(token : String) : Bool
      !@identity.identity(token).nil?
    rescue Failure
      false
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
