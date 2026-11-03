require "azu"
require "../../services/control_plane/request_context"

module JoobQUI::ControlPlane
  class AzuAuthenticator < Azu::Auth::Authenticator
    def initialize(@authenticator : Authenticator)
    end

    def authenticate(context : HTTP::Server::Context) : Principal?
      value = context.request.headers["Authorization"]?.to_s
      cookie = context.request.cookies["joobqui.control_session"]?.try(&.value)
      if value.empty? && cookie
        raise ApiFailure.new(403, "csrf_required") if !{"GET", "HEAD", "OPTIONS"}.includes?(context.request.method) && context.request.headers["X-Requested-With"]? != "joobqui"
        token = cookie
      else
        raise ApiFailure.new(401, "unauthenticated") unless value.matches?(/\ABearer [A-Za-z0-9._-]{1,8192}\z/)
        token = value.byte_slice(7)
      end
      organization = context.request.headers["X-Organization-ID"]?
      # Downloads and browser WebSockets cannot attach custom headers. This is a
      # selector, not authority: the authenticator still verifies membership.
      if /\A\/v1\/environments\/[0-9a-fA-F-]{36}\/console\//.matches?(context.request.path)
        organization ||= context.request.query_params["organization_id"]?
      end
      principal = @authenticator.authenticate(token, organization)
      raise ApiFailure.new(401, "unauthenticated") unless principal
      IdentityPolicy.authorize(principal, context.request.method, context.request.path)
      principal
    end
  end

  class AuthHandler
    include HTTP::Handler
    include Azu::Auth::AuthenticationStage

    def initialize(@authenticator : Authenticator)
      @azu_authenticator = AzuAuthenticator.new(@authenticator)
    end

    def call(context : HTTP::Server::Context) : Nil
      return call_next(context) unless context.request.path.starts_with?("/v1/") || context.request.path == "/auth/mfa" || context.request.path.starts_with?("/auth/mfa/")
      context.joobqui_principal = @azu_authenticator.authenticate(context)
      call_next(context)
    ensure
      context.joobqui_principal = nil
    end
  end

  class EnvironmentHandler
    include HTTP::Handler
    ROUTE = /\A\/v1\/environments\/([0-9a-fA-F-]{36})\/(jobs|queues|dlq|workers|schedules|workflows|workflow-builds|workflow-archive|workflow-schedules)(?:\/[A-Za-z0-9_.:-]{1,200}\/(?:pause|resume|redrive))?\z/

    def initialize(@directory : JoobQPro::Tenancy::Directory, @provider : StoreProvider); end

    def call(context : HTTP::Server::Context) : Nil
      match = ROUTE.match(context.request.path)
      raise ApiFailure.new(404, "environment_not_found") if !match && context.request.path.starts_with?("/v1/environments/") && context.request.path.ends_with?("/jobs")
      return call_next(context) unless match
      principal = context.joobqui_principal || raise ApiFailure.new(401, "unauthenticated")
      id = UUID.new(match[1]) rescue raise ApiFailure.new(404, "environment_not_found")
      raise ApiFailure.new(404, "environment_not_found") if principal.environment_id && principal.environment_id != id
      raise ApiFailure.new(403, "forbidden_role") if context.request.method != "GET" && principal.role == JoobQPro::Tenancy::Role::Viewer
      environment = @directory.find(JoobQPro::Tenancy::Scope.new(principal.organization_id, id))
      raise ApiFailure.new(404, "environment_not_found") unless environment && environment.id == id && environment.organization_id == principal.organization_id && environment.status != "disabled"
      lease = @provider.acquire(environment)
      begin
        context.joobqui_tenant = TenantContext.new(principal, environment, lease.store)
        call_next(context)
      ensure
        context.joobqui_tenant = nil
        lease.close
      end
    end
  end
end
