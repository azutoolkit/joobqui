require "../services/licensing/client"
require "../endpoints/api/saas_auth_endpoints"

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
        context.request.body = nil
        Api::Endpoints::SaasAuth::StartEndpoint.new(@login).call(context)
        return
      elsif path == "/api/v1/saas/callback" && method == "GET"
        context.request.body = nil
        Api::Endpoints::SaasAuth::CallbackEndpoint.new(@login, @identity).call(context)
        return
      elsif path == "/api/v1/license"
        context.request.body = nil
        Api::Endpoints::SaasAuth::LicenseEndpoint.new(@settings).call(context)
        return
      elsif path == "/api/v1/session" && method == "DELETE"
        context.request.body = nil
        Api::Endpoints::SaasAuth::SignOutEndpoint.new(@identity).call(context)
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
        Api::Endpoints::SaasAuth.clear_cookie(context, STATE_COOKIE, "/api/v1/saas")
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
