module JoobQUI::ControlPlane
  class AuthHandler
    include HTTP::Handler
    include Azu::Auth::AuthenticationStage

    def initialize(@authenticator : Authenticator)
    end

    def call(context : HTTP::Server::Context) : Nil
      return call_next(context) if Azu.current_config.router.public_route?(context)
      path = context.request.path
      return call_next(context) unless path.starts_with?("/v1/") || path == "/auth/mfa" || path.starts_with?("/auth/mfa/") || path == "/auth/clients" || path.starts_with?("/auth/clients/")
      context.principal = @authenticator.authenticate(context)
      call_next(context)
    ensure
      context.principal = nil
      context.authly_claims = nil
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
      principal = context.principal.as?(Principal) || raise ApiFailure.new(401, "unauthenticated")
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
