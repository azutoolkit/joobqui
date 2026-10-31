require "./http"
require "./auth"
require "./jobs"
require "./redis_store"
require "./onboarding_http"
require "./operations"
require "./operations_gateway"

module JoobQUI::ControlPlane
  class OpenApiEndpoint
    include Azu::Routable
    DOCUMENT = {{ read_file("#{__DIR__}/openapi.json") }}

    def call(context : HTTP::Server::Context)
      context.response.content_type = "application/json"
      context.response.headers["Cache-Control"] = "no-store"
      context.response << DOCUMENT
    end
  end

  def self.api_handlers(readiness : JoobQPro::Tenancy::Readiness, metrics : String, auth : Authenticator, directory : JoobQPro::Tenancy::Directory, provider : StoreProvider, redis_metrics : MetricsSource? = nil, gateway : OperationsGateway? = nil) : Array(HTTP::Handler)
    handlers = [Azu::Handler::RequestId.new, RequestLog.new, ApiBoundary.new, AuthHandler.new(auth), RequestBodyLimiter.new, OperationsHandler.new(readiness, metrics, redis_metrics)] of HTTP::Handler
    handlers << gateway if gateway
    handlers << EnvironmentHandler.new(directory, provider)
    handlers << JoobQUI::Api::StaticUi.new(ENV["JOOBQUI_UI_DIR"]? || "public/ui")
    handlers
  end

  def self.register_api(app : Azu::App, service : SubmitJob, onboarding : EnvironmentOnboarding? = nil) : Nil
    app.router.post "/v1/environments/:env/jobs", JobsEndpoint.new(service)
    app.router.get "/v1/openapi.json", OpenApiEndpoint.new
    if onboarding
      app.router.post "/v1/environments/probe", EnvironmentOperationsEndpoint.new(onboarding, "probe")
      app.router.post "/v1/environments", EnvironmentOperationsEndpoint.new(onboarding, "create")
      app.router.post "/v1/environments/:env/credentials", EnvironmentOperationsEndpoint.new(onboarding, "rotate")
      app.router.post "/v1/environments/:env/probe", EnvironmentOperationsEndpoint.new(onboarding, "refresh")
    end
  end
end
