module JoobQUI::Licensing
  class SafeRequestLog
    include ::HTTP::Handler

    def call(context : ::HTTP::Server::Context) : Nil
      started = Time.instant
      call_next(context)
    ensure
      ::Log.info { {event: "licensed_request", method: context.request.method, status: context.response.status_code, duration_ms: (Time.instant - (started || Time.instant)).total_milliseconds.round(2)}.to_json }
    end
  end

  # 426 for an SDK below `JOOBQUI_SDK_MIN_VERSION`: unlike the gate's other refusals, its message and details name versions.
  class SdkTooOld < Failure
    getter text : String
    getter details : Hash(String, String)

    def initialize(@text : String, @details : Hash(String, String))
      super(426, "sdk_too_old")
    end
  end

  class LicensedGate
    include HTTP::Handler
    STATE_COOKIE  = "joobqui.saas_state"
    ACCESS_COOKIE = "joobqui.saas"
    # The server's own (local account) session cookie.
    LOCAL_SESSION_COOKIE = "joobqui.session"
    LOCAL_IDENTITY       = %r{\A/api/v1/(accounts|password|email|mfa|users|tokens|auth/oidc|sso)(/|$)}
    SSO_ROUTES           = %r{\A/api/v1/(auth/oidc|sso)(/|$)}
    # `settings`: a server whose licence lapsed or was disconnected must still let an admin fix its connections and
    # reconnect it, so every `/settings` route stays reachable (it is admin-only and needs a console session anyway).
    # `worker-join`: workers that joined by token keep running Core when the licence lapses (Pro stays off through the
    # key binding), and an admin can still list and revoke their tokens (`worker-join-tokens`).
    EXEMPT_ROUTES = %r{\A/api/v1/(capabilities|openapi\.json|license|session|accounts|password|email|mfa|users|tokens|settings|worker-join|worker-join-tokens)(/|$)}

    SDK_WARNINGS = Api::SdkVersion::Warner.new
    # Invalid `JOOBQUI_SDK_MIN_VERSION` values already logged (each once; the Warner's pair is {"min", value}).
    BAD_MINIMUMS = Api::SdkVersion::Warner.new

    @verifier : DeploymentVerifier?
    @identity : RemoteIdentity?
    @authenticator : LicensedAuthenticator?
    @login : LoginState

    # The self-hosted server: licence checks, plus "Sign in with JoobQ" beside local accounts once its licence is
    # verified (the portal vouches for the person and their role in the organization).
    def initialize(@settings : Settings, @verifier : DeploymentVerifier, identity : RemoteIdentity? = nil, joobq_sign_in : Bool = true)
      identity ||= LicensedGate.joobq_identity(@settings) if joobq_sign_in && !Settings.dev_bypass?
      @identity = identity
      @authenticator = identity.try { |remote| LicensedAuthenticator.new(remote) }
      @login = LoginState.new(@settings)
    end

    def self.joobq_identity(settings : Settings) : RemoteIdentity?
      # Trial mode has no deployment at the portal to sign in through: local accounts only.
      settings.verified? && !settings.trial? ? SaaSIdentity.new(settings, SaaSHTTP.new(settings)) : nil
    end

    def initialize(@settings : Settings, @identity : RemoteIdentity, @authenticator : LicensedAuthenticator)
      @verifier = nil
      @login = LoginState.new(@settings)
    end

    def call(context : HTTP::Server::Context) : Nil
      path, method = context.request.path, context.request.method
      context.response.headers["Referrer-Policy"] = "no-referrer"

      if verifier = @verifier
        if path == "/api/v1/license" && method == "GET"
          context.request.body = nil
          Api::Endpoints::SaasAuth::LicenseEndpoint.new(@settings, verifier).call(context)
          return
        end

        if path == "/api/v1/sdk/openapi.json" && method == "GET"
          return call_next(context)
        elsif path == "/api/v1/sdk" || path.starts_with?("/api/v1/sdk/")
          authenticate_sdk_token!(context)
          note_sdk_version(context)
          return call_next(context)
        end

        if remote = @identity
          if path == "/api/v1/saas/start" && method == "GET"
            context.request.body = nil
            Api::Endpoints::SaasAuth::StartEndpoint.new(@login).call(context)
            return
          elsif path == "/api/v1/saas/callback" && method == "GET"
            context.request.body = nil
            Api::Endpoints::SaasAuth::CallbackEndpoint.new(@login, remote).call(context)
            return
          elsif path == "/api/v1/session" && method == "DELETE" && (saas = context.request.cookies[ACCESS_COOKIE]?)
            if context.request.cookies[LOCAL_SESSION_COOKIE]?
              # Signed in both ways: drop the JoobQ sign-in here, and let the server end its own session as usual.
              Api::Endpoints::SaasAuth.clear_cookie(context, ACCESS_COOKIE, "/")
              begin
                remote.revoke(saas.value)
              rescue Failure
                # The portal token still expires; the cookie is gone either way.
              end
            else
              context.request.body = nil
              Api::Endpoints::SaasAuth::SignOutEndpoint.new(remote).call(context)
              return
            end
          end
          # A JoobQ sign-in cookie makes its member the caller; otherwise the local session (or token) is. Only the
          # cookie is looked at here, so a local API token in Authorization never goes to the portal, and a portal
          # that cannot be reached leaves a local session working.
          if (path.starts_with?("/api/v1/") || path == "/metrics") && (saas = context.request.cookies[ACCESS_COOKIE]?) &&
             context.request.headers["Authorization"]?.nil?
            begin
              remote.identity(saas.value).try do |member|
                Api::Role.from_wire?(member.role).try do |role|
                  token = saas.value
                  context.principal = Api::Principal.new("saas:#{member.organization_id}:#{member.subject}", cookie: true, role: role,
                    alive: still_signed_in(remote, token))
                end
              end
            rescue ex : Failure
              raise ex if ex.code == "paid_license_required"
            end
          end
        end

        if SSO_ROUTES.matches?(path)
          unless Settings.dev_bypass? || verifier.sso_allowed?
            raise Failure.new(402, "sso_upgrade_required")
          end
          return call_next(context)
        end

        if EXEMPT_ROUTES.matches?(path)
          return call_next(context)
        end

        if path.starts_with?("/api/v1/") || path == "/metrics"
          unless Settings.dev_bypass? || verifier.eligible?
            raise Failure.new(402, "paid_license_required")
          end
          # An open stream asks the same question every ping interval (a read of the cached entitlement, no portal call).
          # The router ignores a trailing slash, so `/api/v1/stream/` reaches the channel too.
          context.joobqui_licence = -> { Settings.dev_bypass? || verifier.eligible? } if path.rstrip('/') == "/api/v1/stream"
        end

        return call_next(context)
      end

      # Legacy shared-login mode (used by unit specs with RemoteIdentity)
      identity = @identity.not_nil!
      authenticator = @authenticator.not_nil!
      if path == "/api/v1/saas/start" && method == "GET"
        context.request.body = nil
        Api::Endpoints::SaasAuth::StartEndpoint.new(@login).call(context)
        return
      elsif path == "/api/v1/saas/callback" && method == "GET"
        context.request.body = nil
        Api::Endpoints::SaasAuth::CallbackEndpoint.new(@login, identity).call(context)
        return
      elsif path == "/api/v1/license"
        context.request.body = nil
        Api::Endpoints::SaasAuth::LicenseEndpoint.new(@settings).call(context)
        return
      elsif path == "/api/v1/session" && method == "DELETE"
        context.request.body = nil
        Api::Endpoints::SaasAuth::SignOutEndpoint.new(identity).call(context)
        return
      end
      if LOCAL_IDENTITY.matches?(path) || (path == "/api/v1/session" && method != "GET")
        raise Failure.new(403, "saas_managed_identity")
      end
      if path == "/api/v1/sdk/openapi.json" && method == "GET"
        return call_next(context)
      elsif path == "/api/v1/sdk" || path.starts_with?("/api/v1/sdk/")
        authenticate_sdk_token!(context)
        note_sdk_version(context)
        return call_next(context)
      end
      if path.starts_with?("/api/v1/") || path == "/metrics"
        unless path == "/api/v1/capabilities" || path == "/api/v1/openapi.json"
          if Settings.dev_bypass?
            context.principal ||= Api::Principal.new("dev@localhost", cookie: false, role: Api::Role::Admin, env: true)
          else
            raise Failure.new(401, "saas_login_required") unless authenticator.authenticate(context)
          end
        end
      end
      call_next(context)
    rescue ex : Failure
      if context.request.path == "/api/v1/saas/callback"
        Api::Endpoints::SaasAuth.clear_cookie(context, STATE_COOKIE, "/api/v1/saas")
        return redirect(context, "/ui/login?#{URI::Params{"saas_error" => ex.code}}")
      end
      # Never log provider errors, query strings, authorization codes or tokens.
      json(context, envelope(ex), ex.http_status)
    end

    # Whether a JoobQ sign-in is still current (asked again by long-lived calls such as the live stream).
    private def still_signed_in(remote : RemoteIdentity, token : String) : -> Bool
      -> { !(remote.identity(token) rescue nil).nil? }
    end

    private def authenticate_sdk_token!(context : HTTP::Server::Context) : Nil
      expected = ::JoobQUI::Settings::Live.value("JOOBQUI_SDK_TOKEN").try(&.strip.presence) || raise Failure.new(503, "sdk_token_not_configured")
      header = context.request.headers["Authorization"]?
      provided = header.try(&.lchop?("Bearer ")).try(&.strip)
      unless provided && provided.bytesize == expected.bytesize && Crypto::Subtle.constant_time_compare(provided.to_slice, expected.to_slice)
        raise Failure.new(401, "sdk_token_required")
      end
      context.principal = Api::Principal.new("sdk-worker", cookie: false, role: Api::Role::Operator, env: true)
    end

    # Names the server's version on every authenticated SDK call, and warns once per (language, version) about an SDK
    # whose MAJOR.MINOR is behind it. An absent or garbled `X-JoobQ-SDK` is served as usual and logs nothing.
    private def note_sdk_version(context : HTTP::Server::Context) : Nil
      context.response.headers["X-JoobQ-Server"] = ::JoobQUI::VERSION
      language, version = Api::SdkVersion.parse(context.request.headers[Api::SdkVersion::HEADER]?) || return
      refuse_below_minimum!(language, version)
      return unless Api::SdkVersion.older_minor?(version, ::JoobQUI::VERSION)
      if SDK_WARNINGS.first_time?(language, version)
        Api::Handler::Log.warn { "SDK #{Api.clean(language, 40)} #{Api.clean(version, 40)} is older than the server #{::JoobQUI::VERSION}: upgrade the SDK" }
      elsif SDK_WARNINGS.saturated_announcement?
        Api::Handler::Log.warn { "too many distinct SDK versions seen: further SDK version warnings are suppressed" }
      end
    end

    # With `JOOBQUI_SDK_MIN_VERSION` set to X.Y.Z, refuses an SDK below it before the call reaches the gateway. Unset or
    # not X.Y.Z: nobody is refused, and an invalid value is logged once.
    private def refuse_below_minimum!(language : String, version : String) : Nil
      minimum = ::JoobQUI::Settings::Live.value("JOOBQUI_SDK_MIN_VERSION").try(&.strip.presence) || return
      unless Api::SdkVersion.version?(minimum)
        if BAD_MINIMUMS.first_time?("min", minimum)
          Api::Handler::Log.warn { "JOOBQUI_SDK_MIN_VERSION is not X.Y.Z (#{Api.clean(minimum, 40).inspect}): no SDK is refused" }
        end
        return
      end
      return unless Api::SdkVersion.below?(version, minimum)
      raise SdkTooOld.new("joobq #{language} #{version} is older than the oldest this server supports (#{minimum}); upgrade to #{::JoobQUI::VERSION} or later",
        {"min" => minimum, "server" => ::JoobQUI::VERSION, "sdk" => version})
    end

    # The API's error envelope, with the code's JQ code and documentation address after it (`Api::ErrorCodes`).
    private def envelope(ex : Failure) : String
      JSON.build do |json|
        json.object do
          json.field "error" do
            json.object do
              json.field "code", ex.code
              Api::ErrorCodes.write(json, ex.code)
              if ex.is_a?(SdkTooOld)
                json.field "message", ex.text
                json.field "details", ex.details
              else
                json.field "message", message(ex.code)
              end
            end
          end
        end
      end
    end

    private def message(code)
      case code
      when "saas_managed_identity"    then "Accounts and sign-in are managed through JoobQUI SaaS."
      when "paid_license_required"    then "An active paid self-hosted license is required."
      when "sso_upgrade_required"     then "Single sign-on is not included in the current license tier."
      when "deployment_disabled"      then "This self-hosted deployment has been disabled in the Control Plane."
      when "saas_login_required"      then "Sign in through JoobQUI SaaS to continue."
      when "sdk_token_not_configured" then "JOOBQUI_SDK_TOKEN is not configured on this self-hosted instance."
      when "sdk_token_required"       then "A valid Bearer JOOBQUI_SDK_TOKEN is required for /api/v1/sdk/*."
      else                                 "Shared sign-in or license verification could not be completed."
      end
    end

    private def redirect(context, url)
      context.response.status_code = 303
      context.response.headers["Cache-Control"] = "no-store"
      context.response.headers["Location"] = url
    end

    private def json(context, body, status = 200)
      context.response.status_code = status
      context.response.content_type = "application/json"
      context.response.headers["Cache-Control"] = "no-store"
      context.response << body
      nil
    end
  end
end
