require "azu"
require "../../responses/control_plane/json_response"
require "../../requests/control_plane/onboarding_requests"
require "../../services/control_plane/onboarding"

module JoobQUI::ControlPlane
  struct EnvironmentOperationsEndpoint
    include Azu::Endpoint(OnboardingRequest, JsonResponse)

    def initialize(@service : EnvironmentOnboarding, @action : String); end

    private def check_contract?(request : HTTP::Request) : Bool
      false
    end

    def call : JsonResponse
      user = principal.as?(Principal) || raise ApiFailure.new(401, "unauthenticated")
      text = context.request.body.try(&.gets_to_end).to_s
      input = text.empty? ? JSON.parse("{}") : JSON.parse(text)
      id = {"rotate", "refresh"}.includes?(@action) ? (params.path["id"]? || context.request.path.split('/')[3]?) : nil
      code, body = @service.call(user, @action, id, input)
      JsonResponse.new(body, status: code)
    rescue JSON::ParseException
      raise ApiFailure.new(422, "invalid_json")
    end
  end
end
