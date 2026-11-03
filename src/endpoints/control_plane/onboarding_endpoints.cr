module JoobQUI::ControlPlane
  module EnvironmentOnboardingAction
    private def execute_onboarding(service : EnvironmentOnboarding?, action : String, include_id : Bool = false) : JsonResponse
      user = principal.as?(Principal) || raise ApiFailure.new(401, "unauthenticated")
      text = @params.try(&.json) || context.request.body.try(&.gets_to_end).to_s
      input = text.empty? ? JSON.parse("{}") : JSON.parse(text)
      id = include_id ? (params.path["env"]? || params.path["id"]? || context.request.path.split('/')[3]?) : nil
      code, body = service.not_nil!.call(user, action, id, input)
      JsonResponse.new(body, status: code)
    rescue JSON::ParseException
      raise ApiFailure.new(422, "invalid_json")
    end
  end

  struct EnvironmentProbeEndpoint
    include Azu::Endpoint(EnvironmentProbeRequest, Json(Views::EnvironmentProbeResult))
    include EnvironmentOnboardingAction

    post "/v1/environments/probe"
    require_role :admin
    require_scopes "console:write"
    audit! critical: true
    summary "Probe Redis connectivity for a candidate environment"

    def initialize(@service : EnvironmentOnboarding?)
    end

    def call : Json(Views::EnvironmentProbeResult)
      Json(Views::EnvironmentProbeResult).new(execute_onboarding(@service, "probe"))
    end
  end

  struct EnvironmentCreateEndpoint
    include Azu::Endpoint(EnvironmentCreateRequest, Json(Views::EnvironmentOnboarded))
    include EnvironmentOnboardingAction

    post "/v1/environments"
    require_role :admin
    require_scopes "console:write"
    audit! critical: true
    summary "Register and seal a tenant Redis environment"
    success_status 201

    def initialize(@service : EnvironmentOnboarding?)
    end

    def call : Json(Views::EnvironmentOnboarded)
      Json(Views::EnvironmentOnboarded).new(execute_onboarding(@service, "create"))
    end
  end

  struct EnvironmentRotateCredentialsEndpoint
    include Azu::Endpoint(EnvironmentRotateRequest, Json(Views::EnvironmentOnboarded))
    include EnvironmentOnboardingAction

    post "/v1/environments/:env/credentials"
    require_role :admin
    require_scopes "console:write"
    audit! critical: true
    summary "Rotate sealed Redis credentials for an environment"

    def initialize(@service : EnvironmentOnboarding?)
    end

    def call : Json(Views::EnvironmentOnboarded)
      Json(Views::EnvironmentOnboarded).new(execute_onboarding(@service, "rotate", include_id: true))
    end
  end

  struct EnvironmentRefreshProbeEndpoint
    include Azu::Endpoint(OnboardingRequest, Json(Views::EnvironmentProbeResult))
    include EnvironmentOnboardingAction

    post "/v1/environments/:env/probe"
    require_role :admin
    require_scopes "console:write"
    audit! critical: true
    summary "Refresh the cached health probe for an environment"

    def initialize(@service : EnvironmentOnboarding?)
    end

    def call : Json(Views::EnvironmentProbeResult)
      Json(Views::EnvironmentProbeResult).new(execute_onboarding(@service, "refresh", include_id: true))
    end
  end
end
