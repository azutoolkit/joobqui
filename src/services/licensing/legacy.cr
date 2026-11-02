require "./client"
require "../../api/auth"
require "../../api/role"

module JoobQUI::Licensing
  class LicensedAuthenticator < JoobQUI::Api::Authenticator
    def initialize(@identity : RemoteIdentity); end

    def authenticate(context : HTTP::Server::Context) : JoobQUI::Api::Principal?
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

  class SafeRequestLog
    include ::HTTP::Handler

    def call(context : ::HTTP::Server::Context) : Nil
      started = Time.instant
      call_next(context)
    ensure
      ::Log.info { {event: "licensed_request", method: context.request.method, status: context.response.status_code, duration_ms: (Time.instant - (started || Time.instant)).total_milliseconds.round(2)}.to_json }
    end
  end

  class LicensedGate
    include HTTP::Handler
    STATE_COOKIE   = "joobqui.saas_state"
    ACCESS_COOKIE  = "joobqui.saas"
    LOCAL_IDENTITY = %r{\A/api/v1/(accounts|password|email|mfa|users|tokens|auth/oidc|sso)(/|$)}

    def initialize(@settings : Settings, @identity : RemoteIdentity, @authenticator : LicensedAuthenticator)
      @login = LoginState.new(@settings)
    end

    def call(context : HTTP::Server::Context) : Nil
      path, method = context.request.path, context.request.method
      context.response.headers["Referrer-Policy"] = "no-referrer"
      if path == "/api/v1/saas/start" && method == "GET"
        url, state = @login.start
        context.response.cookies << HTTP::Cookie.new(STATE_COOKIE, state, secure: true, http_only: true, samesite: HTTP::Cookie::SameSite::Lax, path: "/api/v1/saas", max_age: 5.minutes)
        return redirect(context, url)
      elsif path == "/api/v1/saas/callback" && method == "GET"
        params = context.request.query_params
        state = context.request.cookies[STATE_COOKIE]?.try(&.value)
        verifier = @login.finish(state, params["state"]?)
        clear(context, STATE_COOKIE, "/api/v1/saas")
        raise Failure.new(403, "login_denied") if params.has_key?("error")
        token = @identity.exchange(params["code"]?.to_s, verifier)
        raise Failure.new(402, "paid_license_required") unless @identity.identity(token)
        context.response.cookies << HTTP::Cookie.new(ACCESS_COOKIE, token, secure: true, http_only: true, samesite: HTTP::Cookie::SameSite::Strict, path: "/", max_age: 1.hour)
        return redirect(context, "/ui/")
      elsif path == "/api/v1/license"
        return json(context, {shared_login: true, issuer: @settings.issuer, configured: true}.to_json)
      elsif path == "/api/v1/session" && method == "DELETE"
        raise Failure.new(403, "csrf_required") unless context.request.headers["X-Requested-With"]? == "joobqui"
        token = context.request.cookies[ACCESS_COOKIE]?.try(&.value)
        clear(context, ACCESS_COOKIE, "/")
        begin
          @identity.revoke(token) if token
        rescue Failure
          # Local sign-out always clears its browser cookie. The server token
          # still expires and can be revoked centrally; never preserve a cookie.
        end
        context.response.status_code = 204
        return
      end
      if LOCAL_IDENTITY.matches?(path) || (path == "/api/v1/session" && method != "GET")
        raise Failure.new(403, "saas_managed_identity")
      end
      if path.starts_with?("/api/v1/") || path == "/metrics"
        unless path == "/api/v1/capabilities" || path == "/api/v1/openapi.json"
          raise Failure.new(401, "saas_login_required") unless @authenticator.authenticate(context)
        end
      end
      call_next(context)
    rescue ex : Failure
      if context.request.path == "/api/v1/saas/callback"
        clear(context, STATE_COOKIE, "/api/v1/saas")
        return redirect(context, "/ui/login?#{URI::Params{"saas_error" => ex.code}}")
      end
      # Never log provider errors, query strings, authorization codes or tokens.
      json(context, {error: {code: ex.code, message: message(ex.code)}}.to_json, ex.http_status)
    end

    private def message(code)
      case code
      when "saas_managed_identity" then "Accounts and sign-in are managed through JoobQUI SaaS."
      when "paid_license_required" then "An active paid self-hosted license is required."
      when "saas_login_required"   then "Sign in through JoobQUI SaaS to continue."
      else                              "Shared sign-in or license verification could not be completed."
      end
    end

    private def clear(context, name, path)
      context.response.cookies << HTTP::Cookie.new(name, "", path: path, secure: true, http_only: true, samesite: HTTP::Cookie::SameSite::Lax, max_age: 0.seconds)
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
