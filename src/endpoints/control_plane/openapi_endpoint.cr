require "azu"
require "../../responses/control_plane/json_response"

module JoobQUI::ControlPlane
  class OpenApiEndpoint
    include Azu::Endpoint(Azu::Request, JsonResponse)
    DOCUMENT = {{ read_file("#{__DIR__}/../../services/control_plane/openapi.json") }}

    private def check_contract?(request : HTTP::Request) : Bool
      false
    end

    def call : JsonResponse
      JsonResponse.new(DOCUMENT)
    end
  end
end
