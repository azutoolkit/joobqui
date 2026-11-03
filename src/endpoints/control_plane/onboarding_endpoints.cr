require "azu"
require "../../responses/control_plane/json_response"
require "../../requests/control_plane/onboarding_requests"
require "../../services/control_plane/onboarding"

module JoobQUI::ControlPlane
  module EnvironmentOnboardingAction
    private def execute_onboarding(service : EnvironmentOnboarding, action : String, include_id : Bool = false) : JsonResponse
      user = principal.as?(Principal) || raise ApiFailure.new(401, "unauthenticated")
      text = context.request.body.try(&.gets_to_end).to_s
      input = text.empty? ? JSON.parse("{}") : JSON.parse(text)
      id = include_id ? (params.path["env"]? || params.path["id"]? || context.request.path.split('/')[3]?) : nil
      code, body = service.call(user, action, id, input)
      JsonResponse.new(body, status: code)
    rescue JSON::ParseException
      raise ApiFailure.new(422, "invalid_json")
    end
  end

  struct EnvironmentProbeEndpoint
    include Azu::Endpoint(EnvironmentProbeRequest, JsonResponse)
    include EnvironmentOnboardingAction

    def initialize(@service : EnvironmentOnboarding)
    end

    private def check_contract?(request : HTTP::Request) : Bool
      false
    end

    def call : JsonResponse
      execute_onboarding(@service, "probe")
    end
  end

  struct EnvironmentCreateEndpoint
    include Azu::Endpoint(EnvironmentCreateRequest, JsonResponse)
    include EnvironmentOnboardingAction

    def initialize(@service : EnvironmentOnboarding)
    end

    private def check_contract?(request : HTTP::Request) : Bool
      false
    end

    def call : JsonResponse
      execute_onboarding(@service, "create")
    end
  end

  struct EnvironmentRotateCredentialsEndpoint
    include Azu::Endpoint(EnvironmentRotateRequest, JsonResponse)
    include EnvironmentOnboardingAction

    def initialize(@service : EnvironmentOnboarding)
    end

    private def check_contract?(request : HTTP::Request) : Bool
      false
    end

    def call : JsonResponse
      execute_onboarding(@service, "rotate", include_id: true)
    end
  end

  struct EnvironmentRefreshProbeEndpoint
    include Azu::Endpoint(OnboardingRequest, JsonResponse)
    include EnvironmentOnboardingAction

    def initialize(@service : EnvironmentOnboarding)
    end

    private def check_contract?(request : HTTP::Request) : Bool
      false
    end

    def call : JsonResponse
      execute_onboarding(@service, "refresh", include_id: true)
    end
  end
end
