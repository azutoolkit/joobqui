module JoobQUI::ControlPlane
  class OpenApiEndpoint
    include Azu::Endpoint(Azu::Request, JsonResponse)

    get "/v1/openapi.json"
    require_role :viewer
    require_scopes "console:read"
    summary "OpenAPI 3.1 specification"

    def initialize(@app : Azu::App, @version : String = "1.0.0")
    end

    def call : JsonResponse
      doc = Azu::OpenAPI.document(@app, Azu::OpenAPI::Info.new("JoobQUI tenant API", @version))
      JsonResponse.new(doc.to_json)
    end
  end
end
