require "sync/mutex"
require "../bootstrap"
require "../../utils/bounded_ttl_cache"

module JoobQUI::Licensing
  class Settings
    getter issuer : String
    getter origin : String
    getter organization_id : UUID
    getter client_id : UUID
    getter secret : String
    getter smart_token : SmartToken?
    getter source : String
    # True only for a licence key whose signature was checked against the trusted keys: its organization and deployment
    # ids are the portal's. A licence that was not verified names ids anyone could type.
    getter? verified : Bool
    # The installation key's private seed from the bootstrap file: check-ins are signed with it (the portal requires it
    # once the server registered the public key at connect). Nil for a server connected by an older version.
    property installation_seed : Bytes? = nil
    # Trial mode: this server has no licence and runs on its organization's 14-day trial key alone (`Settings.trial`).
    # The verified claims of that key; nil for a connected server.
    property trial : ProToken::Claims? = nil

    def trial? : Bool
      !@trial.nil?
    end

    def initialize(
      issuer : String,
      origin : String,
      @organization_id : UUID,
      @client_id : UUID,
      @secret : String,
      @smart_token : SmartToken? = nil,
      @source : String = "env",
      @verified : Bool = false,
    )
      @issuer = Licensing.origin(issuer)
      @origin = Licensing.origin(origin)
      raise Failure.new(503, "invalid_license_client_secret") unless /\A[0-9a-f]{64}\z/i.matches?(@secret)
    end

    # The development escape hatch is compiled in ONLY when the binary is built with `-Ddev_bypass`. The shipped
    # self-hosted image (`Dockerfile.selfhosted`) never passes that flag, so `JOOBQUI_LICENSE_DEV_BYPASS` has no effect
    # there regardless of `CRYSTAL_ENV`. Local `shards build`/specs can opt in with `-Ddev_bypass`.
    def self.dev_bypass?(env = ENV) : Bool
      {% if flag?(:dev_bypass) %}
        %w[1 true yes on].includes?(env["JOOBQUI_LICENSE_DEV_BYPASS"]?.try(&.strip.downcase))
      {% else %}
        false
      {% end %}
    end

    def self.from_smart_token(raw : String, source : String = "env", origin_override : String? = nil, public_keys : Hash(String, String) | String? = nil) : Settings
      token = SmartToken.parse?(raw.strip, public_keys, verify: !public_keys.nil?) || raise Failure.new(503, "invalid_license_configuration")
      resolved_origin = origin_override.try(&.strip.presence) || token.claims.origin
      new(
        token.claims.iss,
        resolved_origin,
        token.claims.organization_id,
        token.claims.deployment_id,
        token.secret.downcase,
        smart_token: token,
        source: source,
        verified: !public_keys.nil?
      )
    rescue ex : Failure
      raise ex
    rescue
      raise Failure.new(503, "invalid_license_configuration")
    end

    # The licence of a `--worker` that joined by token: the licence's signed part (the JWT, which the web process sends
    # in the join bundle), verified against the keys this binary trusts. The worker never checks in, so it gets no
    # check-in secret: the one it is given is random and known to nobody (a check-in with it would be refused). It
    # serves `ProKeyBinding.refusal` (organization and deployment) only. Raises `invalid_license_configuration`.
    def self.from_claims(jwt_token : String, public_keys : Hash(String, String) | String? = TrustedKeys.resolve) : Settings
      claims = SmartToken.verified_claims(jwt_token.strip, public_keys) || raise Failure.new(503, "invalid_license_configuration")
      new(claims.iss, claims.origin, claims.organization_id, claims.deployment_id, Random::Secure.hex(32), source: "join", verified: true)
    rescue ex : Failure
      raise ex
    rescue
      raise Failure.new(503, "invalid_license_configuration")
    end

    # The licence this process runs under: the key the server got by signing in with JoobQ, kept in the setup
    # wizard's encrypted file (`Bootstrap.document`), verified against the keys compiled into the binary. A build made
    # with `-Ddev_bypass` and `JOOBQUI_LICENSE_DEV_BYPASS=1` runs without one. Raises `license_not_connected` when
    # there is none.
    def self.from_store(document : Bootstrap::Document? = Bootstrap.document, env = ENV,
                        public_keys : Hash(String, String) | String? = TrustedKeys.resolve(env)) : Settings
      if key = document.try(&.license)
        settings = from_smart_token(key, source: "joobq", public_keys: public_keys)
        settings.installation_seed = document.try(&.installation_seed)
        return settings
      end

      if dev_bypass?(env)
        port = env["PORT"]?.try(&.strip.presence) || "8080"
        origin = "https://localhost:#{port}"
        return new(
          origin,
          origin,
          UUID.new("00000000-0000-0000-0000-000000000000"),
          UUID.new("00000000-0000-0000-0000-000000000000"),
          "0" * 64,
          source: "dev_bypass"
        )
      end

      if settings = trial(env)
        return settings
      end

      raise Failure.new(503, "license_not_connected")
    end

    TRIAL_KEY_ENV  = "JOOBQ_PRO_LICENSE"
    TRIAL_FILE_ENV = "JOOBQ_PRO_LICENSE_FILE"
    # Who signs trial keys. Trial mode never calls it.
    TRIAL_ISSUER = "https://app.joobq.io"

    # Trial mode: the settings of a server that never connected to the portal and holds its organization's trial Pro
    # key (in `JOOBQ_PRO_LICENSE` or the file `JOOBQ_PRO_LICENSE_FILE` names; the setup page saves it under the same
    # name). The key must verify against the trusted Pro keys and be of type trial; a paid key never starts a server,
    # it belongs to a connected deployment. An EXPIRED trial key still gives settings: the server then starts with its
    # console locked (`DeploymentVerifier#eligible?` is false) while the SDK gateway keeps serving plain jobs, as on a
    # server whose paid licence lapsed. Nil when there is no such key.
    #
    # The organization is the key's signed subject, so `ProKeyBinding` accepts the key for this process; there is no
    # deployment at the portal, no check-in and no secret (the placeholder is never sent anywhere).
    def self.trial(env = ENV, keys : Hash(String, Bytes)? = nil) : Settings?
      raw = env[TRIAL_KEY_ENV]?.try(&.strip.presence)
      raw ||= env[TRIAL_FILE_ENV]?.try(&.strip.presence).try { |path| (File.read(path).strip.presence rescue nil) }
      return nil unless raw
      # Resolved here, inside the rescue: a key override that cannot be read means no trial mode, not a crash at start.
      claims = ProToken.verify?(raw, keys || ProTrustedKeys.resolve) || return nil
      return nil unless claims.type.trial?
      organization = UUID.parse?(claims.subject) || return nil
      origin = env["JOOBQUI_PUBLIC_URL"]?.try(&.strip.presence).try { |url| (Licensing.origin(url) rescue nil) } || "https://localhost"
      settings = new(TRIAL_ISSUER, origin, organization, organization, "0" * 64, source: "trial", verified: true)
      settings.trial = claims
      settings
    rescue
      nil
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

    def post_json(path : String, body : String) : JSON::Any
      post(path, URI::Params.new)
    end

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

    # How far the portal's clock is ahead of this host's, learnt from its `Date` header when it refused a signature for
    # the clock: signed check-ins then use the portal's time, so a host clock that drifted does not lose the licence.
    @clock_offset = Time::Span.zero
    @clock_lock = Sync::Mutex.new

    def post_json(path : String, body : String) : JSON::Any
      post_signed(path, body, retry: true)
    end

    # The headers of a check-in to *path* with *body*: the deployment's Basic credentials and, once the server has an
    # installation key, its signature (at the portal's time, when the portal said this host's clock is off).
    def checkin_headers(path : String, body : String) : HTTP::Headers
      headers = HTTP::Headers{
        "Authorization" => "Basic #{Base64.strict_encode("#{@settings.client_id}:#{@settings.secret}")}",
        "Content-Type"  => "application/json",
      }
      if seed = @settings.installation_seed
        offset = @clock_lock.synchronize { @clock_offset }
        InstallationKey.headers(seed, @settings.client_id.to_s, path, body, Time.utc + offset).each { |name, value| headers[name] = value }
      end
      headers
    end

    def follow_portal_clock(portal_time : Time) : Nil
      @clock_lock.synchronize { @clock_offset = portal_time - Time.utc }
    end

    private def post_signed(path : String, body : String, retry : Bool) : JSON::Any
      headers = checkin_headers(path, body)
      skew = nil.as(Time?)
      result = request do |client|
        answer = nil.as(JSON::Any?)
        client.post(path, headers, body) do |response|
          text = IO::Memory.new
          IO.copy(response.body_io, text, 65537)
          if response.status_code == 402
            raise Failure.new(402, "paid_license_required")
          elsif response.status_code == 403
            raise Failure.new(403, "deployment_disabled")
          elsif response.status_code == 401
            if retry && text.to_s.includes?("signature_clock_skew") && (date = response.headers["Date"]?)
              skew = HTTP.parse_time(date)
              next
            end
            raise Failure.new(401, "invalid_license_credentials")
          end
          raise Failure.new(503, "license_service_unavailable") unless response.status_code.in?(200..299) && text.size <= 65536
          answer = JSON.parse(text.to_s)
        end
        answer || JSON::Any.new(nil)
      end
      if portal_time = skew
        follow_portal_clock(portal_time)
        return post_signed(path, body, retry: false)
      end
      result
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
    @lock = Sync::Mutex.new
    # A credential the portal answered "not active" for: anyone can put one in a cookie, so it is remembered briefly and
    # the portal is not asked again for each request (it would starve real sign-ins of the portal's rate limit).
    @inactive = BoundedTtlCache(String, Bool).new(30.seconds, 1_024)

    def initialize(@settings : Settings, @http : LicenseHTTP, @clock : -> Time::Instant = -> { Time.instant }, @public_keys : Hash(String, String) | String? = TrustedKeys.resolve); end

    private def credential?(token : String) : Bool
      /\A[0-9a-f]{64}\z/.matches?(token) || (token.bytesize <= 4096 && /\A[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\z/.matches?(token))
    end

    def verify_jwt(token : String) : Hash(String, JSON::Any)
      keys = @public_keys || raise Failure.new(503, "invalid_license_response")
      # Pinned trust root: the issuer's assertions are verified against the baked keys, NOT against a JWKS fetched from
      # the customer-settable issuer URL. The explicit RS256 algorithm means `none` and HMAC (public-key-as-secret)
      # forgeries are rejected regardless of the token header.
      payload =
        case keys
        when Hash(String, String)
          decoded = JWT.decode(token, algorithm: JWT::Algorithm::RS256, verify: true, validate: false) do |header, _payload|
            kid = header["kid"]?.try(&.as_s)
            (kid && keys[kid]?) || keys.values.first? || raise Failure.new(503, "invalid_license_response")
          end
          decoded[0]
        else
          decoded = JWT.decode(token, key: keys.as(String), algorithm: JWT::Algorithm::RS256, verify: true, validate: false)
          decoded[0]
        end
      claims = payload.as_h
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
      return nil if @inactive.get?(hash)
      cached = @lock.synchronize { @cache[hash]? }
      if cached && @clock.call - cached[1] < 5.seconds && cached[0].expires_at > Time.utc.to_unix
        return cached[0]
      end
      jwt_claims = token.includes?('.') ? verify_jwt(token) : nil
      result = @http.post("/oauth/introspect", URI::Params{"token" => token})
      unless result["active"].as_bool
        @lock.synchronize { @cache.delete(hash) }
        raise Failure.new(402, "paid_license_required") if result["reason"]?.try(&.as_s?) == "paid_license_required"
        @inactive.set(hash, true)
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

  # Verifies and refreshes the self-hosted deployment's license entitlements:
  # 1. Checks Redis (`joobqui:license:active_token:<deployment_id>`) for an auto-renewed SmartToken
  # 2. Falls back to the key the server got by signing in with JoobQ (`Settings.from_store`)
  # 3. Periodically sends a heartbeat (`POST /v1/licensing/heartbeat`) and persists renewed tokens to Redis
  # 4. Grants a 7-day grace window (GRACE_WINDOW) if the Control Plane is temporarily unreachable while `paid_until > Time.utc`
  class DeploymentVerifier
    REDIS_PREFIX = "joobqui:license:active_token:"
    # Where the renewed Pro token is published for in-process joobq-pro and local Crystal workers to read.
    PRO_REDIS_PREFIX = "joobqui:license:pro_token:"
    # Pro features keep working for 7 days after a deployment last reached the portal; after that Pro switches off
    # while Core keeps running. (Governs the licence entitlement's offline grace; the in-process Pro token carries
    # its own `exp`, re-checked offline by joobq-pro.)
    GRACE_WINDOW = 7.days
    # How far ahead of this host's clock a renewed licence may be dated and still count as a past check-in.
    CLOCK_SKEW = 5.minutes

    LOG = ::Log.for("joobqui.license")

    class_property current : DeploymentVerifier?
    # Telemetry the next renewal reports to the portal (advisory; surfaced on the platform admin pages). Other
    # subsystems (joobq-pro worker accounting) set these; they default to this process reporting itself.
    class_property reported_worker_count : Int32 = 0
    class_property reported_pro_features : Array(String) = [] of String

    getter settings : Settings
    getter source : String
    getter active_token : SmartToken?
    getter last_successful_heartbeat : Time?
    # When the last check-in succeeded, on the monotonic clock: the grace window is measured with it, so turning the
    # host's wall clock back cannot stretch the window (`Time.utc` would).
    @last_successful_check_in : Time::Instant?
    # How old the last check-in already was when this process learnt of it. Zero for a check-in this process made; the
    # age of the renewed licence a restart found in Redis (its portal-signed `iat` is the time of that check-in).
    @check_in_age : Time::Span = Time::Span.zero
    # The claims of the Pro token currently distributed (nil when the deployment has no Pro entitlement).
    @active_pro_token : ProToken::Claims?
    @entitlement : Entitlement
    @lock = Mutex.new
    @public_keys : Hash(String, String) | String?
    @pro_public_keys : Hash(String, Bytes)
    @running = Atomic(Bool).new(false)

    def initialize(
      @settings : Settings,
      @http : LicenseHTTP = SaaSHTTP.new(settings),
      @public_keys : Hash(String, String) | String? = TrustedKeys.resolve,
      @pro_public_keys : Hash(String, Bytes) = ProTrustedKeys.resolve,
      @clock : -> Time::Instant = -> { Time.instant },
    )
      @source = @settings.source
      # Only ever trust a token that verifies against the baked keys; a token that cannot be verified (forged, or no
      # trust root configured) is treated as if no token were present.
      @active_token = verify_token(@settings.smart_token.try(&.raw))
      @entitlement = initial_entitlement
      load_from_redis!
      load_pro_from_redis!
    end

    def redis_key : String
      "#{REDIS_PREFIX}#{@settings.client_id}"
    end

    def pro_redis_key : String
      "#{PRO_REDIS_PREFIX}#{@settings.client_id}"
    end

    # The claims of the Pro token currently distributed (nil when there is no Pro entitlement), read under the lock.
    def active_pro_token : ProToken::Claims?
      @lock.synchronize { @active_pro_token }
    end

    # The installation id the check-ins report: the one saved in the bootstrap file (shared by restarts and replicas on
    # the volume), else the host name and pid of this process.
    def instance_id : String
      if id = Bootstrap.document.try(&.instance_id)
        return id if /\A[A-Za-z0-9._:-]{1,128}\z/.matches?(id)
      end
      # No saved id (a data volume that could not be written): this process.
      base = "#{System.hostname}:#{Process.pid}"
      cleaned = base.gsub(/[^A-Za-z0-9._:-]/, "-")
      cleaned.byte_slice(0, Math.min(cleaned.bytesize, 128))
    rescue
      "pid:#{Process.pid}"
    end

    # Verifies a raw Pro token against the embedded Ed25519 keys and, when it is valid and issued to this licence
    # (`ProKeyBinding.refusal`), stores it in Redis for this deployment's `--worker` processes and makes it this
    # process's joobq-pro key. A token that does not verify or belongs to another organization or deployment is NOT
    # trusted — and when a successful check-in returns no usable Pro token (withdrawn) the previously distributed
    # token is CLEARED, so a revocation takes effect at the next renewal. An EXPIRED token of this licence is kept
    # (the one a restart finds in Redis): joobq-pro applies its grace and then refuses only new Pro work. Returns the
    # verified claims, or nil.
    private def adopt_pro_token(raw : String?) : ProToken::Claims?
      claims = ProToken.verify?(raw, @pro_public_keys)
      claims = nil if claims && ProKeyBinding.refusal(claims, @settings, expired_ok: true)
      if claims.nil?
        clear_pro_token!
        return nil
      end
      token = raw.not_nil!.strip
      begin
        JoobQ::RedisStore.instance.redis.set(pro_redis_key, token)
      rescue
        # Non-fatal: Redis may be briefly unavailable.
      end
      ProKeyBinding.install(token)
      @lock.synchronize { @active_pro_token = claims }
      claims
    end

    # Forgets the distributed Pro token: removes it from Redis and clears the cached claims, and this process falls back
    # to a hand-set key issued to this licence (a trial), if any, else to no key: Pro switches off once joobq-pro's
    # re-check lapses. Core keeps working.
    private def clear_pro_token! : Nil
      begin
        JoobQ::RedisStore.instance.redis.del(pro_redis_key)
      rescue
        # Non-fatal.
      end
      ProKeyBinding.install(ProKeyBinding.choose(@settings, nil, keys: @pro_public_keys))
      @lock.synchronize { @active_pro_token = nil }
    end

    # On boot, adopt any Pro token a previous run persisted to Redis (verified first), so Pro survives a restart
    # until the next heartbeat.
    def load_pro_from_redis! : ProToken::Claims?
      raw = JoobQ::RedisStore.instance.redis.get(pro_redis_key)
      return nil unless raw && !raw.empty?
      adopt_pro_token(raw)
    rescue
      nil
    end

    # Parses and cryptographically verifies a raw smart token against the baked key ring. Returns nil when there is no
    # trust root, when the token is forged, or when it is malformed — never a token decoded with JWT alg:none. A
    # genuine licence of another deployment, organization or issuer (one key pair signs every customer's licences) is
    # refused too: it must not lend this server its tier, seats or expiry.
    private def verify_token(raw : String?) : SmartToken?
      return nil if raw.nil? || raw.empty?
      keys = @public_keys
      return nil if keys.nil?
      token = SmartToken.parse?(raw, keys, verify: true) || return nil
      own?(token.claims) ? token : nil
    end

    private def own?(claims : EntitlementClaims) : Bool
      claims.org == @settings.organization_id.to_s && claims.cid == @settings.client_id.to_s &&
        (Licensing.origin(claims.iss) rescue nil) == @settings.issuer
    end

    # What a renewed licence is kept as in Redis: its signed part only. The deployment secret stays in the encrypted
    # settings file; Redis is shared state, and the secret is the deployment's check-in credential.
    private def redis_form(token : SmartToken) : String
      token.jwt_token
    end

    # A renewed licence read back from Redis, with this deployment's own secret. Accepts the full key an earlier
    # version stored (its secret part is ignored).
    private def from_redis_form(raw : String) : String?
      parts = SmartToken.signed_part(raw).split('.')
      return nil unless parts.size == 3 && parts.none?(&.empty?)
      "#{SmartToken::PREFIX}#{parts.join('.')}.#{@settings.secret}"
    end

    private def initial_entitlement : Entitlement
      if @settings.source == "dev_bypass" || Settings.dev_bypass?
        return Entitlement.new(
          eligible: true,
          status: "active",
          tier: "enterprise",
          max_users: 0,
          max_deployments: Tier::Enterprise.default_max_deployments,
          sso_allowed: true,
          paid_until: Time.utc + 365.days,
          organization_id: @settings.organization_id,
          deployment_id: @settings.client_id
        )
      end

      if trial = @settings.trial
        return trial_entitlement(trial)
      end

      if token = @active_token
        expired = token.expired?(Time.utc)
        Entitlement.from_claims(
          token.claims,
          token.raw,
          eligible: !expired,
          status: expired ? "expired" : "active"
        )
      else
        # No verified token: the deployment is unlicensed. Core, health and the local-identity/login routes keep
        # working; the licensed gate refuses everything else, exactly as it does for an expired licence.
        Entitlement.ineligible("unlicensed")
      end
    end

    def load_from_redis! : SmartToken?
      redis = JoobQ::RedisStore.instance.redis
      stored = redis.get(redis_key)
      return nil unless stored && !stored.empty?
      # An earlier version stored the whole key, secret included: keep only its signed part from now on.
      redis.set(redis_key, SmartToken.signed_part(stored)) if stored.starts_with?(SmartToken::PREFIX)
      # Redis is shared, untrusted state: a renewed token is adopted only after it verifies against the baked keys, is
      # this deployment's own, and is not older than the licence already held (an old key put back must not restore a
      # tier or limits that have since changed).
      parsed = verify_token(from_redis_form(stored)) || return nil
      if (current = @active_token) && parsed.claims.iat < current.claims.iat
        return nil
      end
      apply_token!(parsed, "redis")
      resume_grace!(parsed)
      parsed
    rescue
      nil
    end

    # A restart must not end the offline grace: the renewed licence in Redis is the portal's signed record of the last
    # check-in (it is issued at each one), so the grace window resumes from its `iat` instead of starting empty. It is
    # never longer than it would have been without the restart. A licence issued in the future (the wall clock was set
    # back) resumes nothing: with no trustworthy age the server waits for a real check-in.
    private def resume_grace!(token : SmartToken, now : Time = Time.utc) : Nil
      age = now - token.claims.issued_at
      return if age < -CLOCK_SKEW || age > GRACE_WINDOW
      @lock.synchronize do
        next if @last_successful_check_in
        @last_successful_check_in = @clock.call
        @check_in_age = age.negative? ? Time::Span.zero : age
        @last_successful_heartbeat = token.claims.issued_at
      end
    end

    def apply_token!(token : SmartToken, source : String = @source) : Entitlement
      @lock.synchronize do
        @active_token = token
        @source = source
        expired = token.expired?(Time.utc)
        @entitlement = Entitlement.from_claims(
          token.claims,
          token.raw,
          eligible: !expired,
          status: expired ? "expired" : "active"
        )
      end
    end

    def entitlement : Entitlement
      if trial = @settings.trial
        return trial_entitlement(trial) # read from the key each time: it ends without a restart
      end
      @lock.synchronize { @entitlement }
    end

    # Trial mode: Pro's limits for one server, until the trial key expires. No single sign-on (Enterprise).
    private def trial_entitlement(trial : ProToken::Claims, now : Time = Time.utc) : Entitlement
      ended = trial.expired?(now)
      Entitlement.new(
        eligible: !ended,
        status: ended ? "expired" : "trial",
        tier: "pro",
        max_users: 0,
        max_deployments: 1,
        sso_allowed: false,
        paid_until: trial.expires_at,
        organization_id: @settings.organization_id,
        deployment_id: nil
      )
    end

    def eligible?(now : Time = Time.utc) : Bool
      return true if Settings.dev_bypass? || @settings.source == "dev_bypass"
      if trial = @settings.trial
        return !trial.expired?(now)
      end
      ent = entitlement
      return false unless ent.eligible
      return false if ent.status.in?("disabled", "unpaid", "expired", "unlicensed")
      if pu = ent.paid_until
        return false if pu <= now
      end
      true
    end

    def status : String
      ent = entitlement
      if (pu = ent.paid_until) && pu <= Time.utc && ent.status == "active"
        "expired"
      else
        ent.status
      end
    end

    def tier : String
      entitlement.tier
    end

    # When this server's trial ends, nil when it is not on one: the trial key it was started on, or, for a server
    # connected to an organization on its trial, the end of the licence (the Pro key the portal renews is of type trial).
    def trial_until : Time?
      if trial = @settings.trial
        return trial.expires_at
      end
      active_pro_token.try(&.type.trial?) ? paid_until : nil
    end

    def max_users : Int32
      entitlement.max_users
    end

    def max_deployments : Int32
      entitlement.max_deployments
    end

    def sso_allowed? : Bool
      eligible? && entitlement.sso_allowed?
    end

    def paid_until : Time?
      entitlement.paid_until
    end

    def active_users_count : Int32
      return 0 unless JoobQUI.database_configured?
      # The accounts model is part of the self-hosted app, not of the API library (`src/services/api.cr`), whose
      # specs build without it; such a build has no accounts to count.
      {% if JoobQUI.has_constant?("AccountRecord") %}
        JoobQUI::AccountRecord.where(active: true).count.to_i
      {% else %}
        0
      {% end %}
    rescue
      0
    end

    # Performs an immediate heartbeat to the Control Plane (`/v1/licensing/heartbeat`),
    # updates in-memory entitlements, and persists any renewed smart token into Redis.
    def heartbeat!(active_users : Int32 = active_users_count, version : String = JoobQUI::VERSION) : Entitlement
      return entitlement if @settings.trial? # trial mode never calls the portal
      payload = {
        origin:       @settings.origin,
        active_users: active_users,
        version:      version,
        instance_id:  instance_id,
        worker_count: DeploymentVerifier.reported_worker_count,
        pro_features: DeploymentVerifier.reported_pro_features,
      }.to_json

      response = @http.post_json("/v1/licensing/heartbeat", payload)

      # Never trust the heartbeat body: the entitlement is derived only from the renewed token's verified claims. A
      # response that carries no verifiable token is treated as an unreachable/invalid portal, not as a valid grant.
      new_key = response["license_key"]?.try(&.as_s?)
      verified = verify_token(new_key)
      raise Failure.new(503, "invalid_license_response") if verified.nil?

      # Adopt the Pro token if present and verifiable; a revoked/ineligible deployment gets none and Pro switches
      # off locally once the in-process token's own grace lapses. An unverifiable Pro token is never written.
      adopt_pro_token(response["pro_license_key"]?.try(&.as_s?))

      expired = verified.expired?(Time.utc)
      updated = Entitlement.from_claims(
        verified.claims,
        verified.raw,
        eligible: !expired,
        status: expired ? "expired" : "active"
      )

      @lock.synchronize do
        @last_successful_heartbeat = Time.utc
        @last_successful_check_in = @clock.call
        @check_in_age = Time::Span.zero
        @entitlement = updated
        @active_token = verified
        @source = "redis"
        begin
          JoobQ::RedisStore.instance.redis.set(redis_key, redis_form(verified))
        rescue
          # Non-fatal if Redis is temporarily unavailable
        end
      end
      updated
    rescue ex : Failure
      if ex.http_status.in?(401, 402, 403)
        # The portal refused this deployment. Disabled, or credentials rotated or wrong (403, 401): a revocation, so
        # the Pro key it delivered earlier goes too, here and for the workers. Unpaid (402): the key stays and runs
        # out by itself (its expiry, 7 days of grace for a paid key, then only new Pro work is refused), so a late
        # payment does not fail the work in flight.
        clear_pro_token! unless ex.http_status == 402
        @lock.synchronize do
          new_status = ex.http_status == 403 ? "disabled" : "unpaid"
          @entitlement = Entitlement.new(
            eligible: false,
            status: new_status,
            tier: @entitlement.tier,
            max_users: @entitlement.max_users,
            max_deployments: @entitlement.max_deployments,
            sso_allowed: false,
            paid_until: @entitlement.paid_until,
            organization_id: @settings.organization_id,
            deployment_id: @settings.client_id
          )
        end
        raise ex
      end
      handle_unreachable!(ex)
    rescue ex
      handle_unreachable!(Failure.new(503, "license_service_unavailable"))
    end

    private def handle_unreachable!(failure : Failure) : Entitlement
      now = Time.utc
      ent = entitlement
      last_check_in, age_then = @lock.synchronize { {@last_successful_check_in, @check_in_age} }
      # Grace applies only after at least one successful check-in. With no prior heartbeat there is NO grace: a
      # deployment must reach the portal at least once before it may keep running through an outage. Otherwise a
      # merely-valid token could run offline forever. Measured on the monotonic clock, so a wall clock set back does
      # not lengthen it.
      offline = last_check_in ? (@clock.call - last_check_in) + age_then : nil
      if offline && offline <= GRACE_WINDOW && ent.eligible && (pu = ent.paid_until) && pu > now
        left = GRACE_WINDOW - offline
        LOG.warn { "Licence check-in failed (#{failure.code}); the portal was last reached #{offline.total_hours.to_i} h ago. The console keeps working for #{left.total_hours.to_i} h more without it." }
        return ent
      end
      LOG.error { "Licence check-in failed (#{failure.code}) and the offline grace of #{GRACE_WINDOW.total_days.to_i} days is used up or never started: the console is locked until the portal is reached. Workers keep running." }
      # Fail closed: downgrade the in-memory entitlement so the licensed gate refuses until the portal is reachable.
      @lock.synchronize do
        @entitlement = Entitlement.new(
          eligible: false,
          status: "unreachable",
          tier: ent.tier,
          max_users: ent.max_users,
          max_deployments: ent.max_deployments,
          sso_allowed: false,
          paid_until: ent.paid_until,
          organization_id: @settings.organization_id,
          deployment_id: @settings.client_id
        )
      end
      raise failure
    end

    # When this process starts without a stored Pro key (its first start, or after a revocation), checks in once
    # before the server builds its Pro objects (workflow client, conductor, alerts), waiting at most `wait`, so a
    # first-time deployment runs Pro without a restart. True when a check-in was started here: the background loop
    # then waits a full interval before its own. Errors are left to the background loop, as there.
    def first_check_in!(wait : Time::Span = 10.seconds) : Bool
      return false if Settings.dev_bypass? || @settings.source == "dev_bypass"
      return false if @settings.trial? # no deployment at the portal: nothing to check in
      return false unless active_pro_token.nil?
      return false if JoobQPro::Licensing.licensed? # already has Pro (a hand-set trial key of this licence)
      done = ::Channel(Nil).new(1)
      spawn(name: "joobqui-license-first-check-in") do
        begin
          heartbeat!
        rescue ex : Failure
          ::Log.for("joobqui.license").warn { "The first licence check-in was refused (#{ex.code})." }
        rescue ex
          ::Log.for("joobqui.license").warn { "The first licence check-in failed (#{ex.class.name}); retrying later." }
        end
        done.send(nil)
      end
      select
      when done.receive
      when timeout(wait)
        ::Log.for("joobqui.license").info { "The first licence check-in is taking longer than #{wait.total_seconds.to_i} s; starting without waiting." }
      end
      true
    end

    def start_background_heartbeat!(interval : Time::Span = 15.minutes, first_after : Time::Span = Time::Span.zero) : Nil
      return if Settings.dev_bypass? || @settings.source == "dev_bypass"
      return if @settings.trial?
      return unless @running.compare_and_set(false, true)
      spawn do
        sleep first_after if first_after > Time::Span.zero
        while @running.get
          begin
            heartbeat!
          rescue ex : Failure
            # An unreachable portal is logged where the grace is decided; a refusal is logged here.
            LOG.warn { "The portal refused the licence check-in (#{ex.code})." } if ex.http_status.in?(401, 402, 403)
          rescue ex
            LOG.warn { "Licence check-in failed (#{ex.class.name})." }
          end
          sleep interval
        end
      end
    end

    def stop_background_heartbeat! : Nil
      @running.set(false)
    end
  end
end
