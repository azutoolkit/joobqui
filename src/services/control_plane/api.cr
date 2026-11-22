module JoobQUI::ControlPlane
  def self.configure_auth!(app : Azu::App) : Nil
    auth = app.config.auth
    return if auth.enabled?
    auth.authenticate { |ctx| ctx.principal? }
    auth.role_hierarchy(:viewer, :operator, :admin)
    auth.unauthorized_code = "unauthenticated"
    auth.forbidden_code = "forbidden_role"
    auth.enrolment_error_code = "mfa_enrollment_required"
    app.config.error_renderer = ->(ctx : HTTP::Server::Context, err : Azu::Response::Error) do
      ApiBoundary.render_azu_error(ctx, err)
    end
  end

  def self.api_handlers(readiness : JoobQPro::Tenancy::Readiness, metrics : String, auth : Authenticator) : Array(HTTP::Handler)
    handlers = [
      Azu::Handler::RequestId.new,
      RequestLog.new,
      ControlPlane.security_headers,
      ApiBoundary.new,
      AuthHandler.new(auth),
      RequestBodyLimiter.new,
      OperationsHandler.new(readiness, metrics),
    ] of HTTP::Handler
    handlers << JoobQUI::Api::StaticUi.new(ENV["JOOBQUI_UI_DIR"]? || "public/ui")
    handlers
  end

  def self.register_api(app : Azu::App) : Nil
    configure_auth!(app)
    app.routes do
      endpoint OpenApiEndpoint.new(app)
    end
  end
end
