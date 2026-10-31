require "./onboarding"

module JoobQUI::ControlPlane
  struct EnvironmentOperationsEndpoint
    include Azu::Routable

    def initialize(@service : EnvironmentOnboarding, @action : String); end

    def call(context : HTTP::Server::Context)
      principal = context.joobqui_principal || raise ApiFailure.new(401, "unauthenticated")
      text = context.request.body.try(&.gets_to_end).to_s
      input = text.empty? ? JSON.parse("{}") : JSON.parse(text)
      id = {"rotate", "refresh"}.includes?(@action) ? context.request.path.split('/')[3]? : nil
      code, body = @service.call(principal, @action, id, input)
      context.response.status_code = code
      context.response.content_type = "application/json"
      context.response.headers["Cache-Control"] = "no-store"
      context.response << body
    rescue JSON::ParseException
      raise ApiFailure.new(422, "invalid_json")
    end
  end
end
