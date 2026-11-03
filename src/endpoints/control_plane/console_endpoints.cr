require "azu"
require "../../responses/control_plane/json_response"
require "../../requests/control_plane/console_requests"
require "../../services/control_plane/console"

module JoobQUI::ControlPlane
  struct ConsoleEndpoint
    include Azu::Endpoint(ConsoleRequest, JsonResponse)

    def initialize(@directory : ConsoleDirectory, @fleet : FleetTelemetry, @action : String, @sessions : BrowserSessions); end

    private def check_contract?(request : HTTP::Request) : Bool
      false
    end

    def call : JsonResponse
      principal = context.joobqui_principal || raise ApiFailure.new(401, "unauthenticated")
      response = context.response
      if @action == "session"
        if context.request.method == "POST"
          raise ApiFailure.new(410, "credential_login_retired") if ENV["JOOBQUI_AUTH_MODE"]? == "authly"
          raise ApiFailure.new(403, "human_session_required") if principal.kind != "human"
          begin
            body = context.request.body || raise ApiFailure.new(422, "invalid_session_request")
            raise ApiFailure.new(422, "invalid_session_request") unless JSON.parse(body.gets_to_end).as_h.empty?
          rescue JSON::ParseException | TypeCastError
            raise ApiFailure.new(422, "invalid_session_request")
          end
          header = context.request.headers["Authorization"]?.to_s
          raise ApiFailure.new(401, "unauthenticated") unless header.starts_with?("Bearer ") && header.bytesize == 71
          # Issue a separate, scoped browser session; parent expiry/revocation
          # is checked on every request. Logout never revokes automation tokens.
          response.cookies << HTTP::Cookie.new("joobqui.control_session", @sessions.issue(principal, header.byte_slice(7)), path: "/", secure: true, http_only: true, samesite: HTTP::Cookie::SameSite::Strict, max_age: 1.hour)
        elsif context.request.method == "DELETE"
          @sessions.revoke(context.request.cookies["joobqui.control_session"]?.try(&.value).to_s, principal)
          response.cookies << HTTP::Cookie.new("joobqui.control_session", "", path: "/", secure: true, http_only: true, samesite: HTTP::Cookie::SameSite::Strict, max_age: 0.seconds)
          return JsonResponse.new("{}")
        end
        JsonResponse.new(@directory.organizations(principal))
      elsif @action == "organizations"
        JsonResponse.new(@directory.organizations(principal))
      else
        offset = (context.request.query_params["offset"]? || "0").to_i?
        raise ApiFailure.new(422, "invalid_offset") unless offset && (0..100000).includes?(offset)
        id = context.request.query_params["environment"]?
        environments = id ? [@directory.environment(principal, UUID.new(id))] : @directory.environments(principal, offset)
        if @action == "environments"
          JsonResponse.new({environments: environments.first(8).map { |row| ConsoleDirectory.present(row) }, next_offset: environments.size > 8 ? offset + 8 : nil}.to_json)
        else
          JsonResponse.new(@fleet.call(principal, environments.first(8)))
        end
      end
    rescue ArgumentError
      raise ApiFailure.new(422, "invalid_environment_request")
    end
  end

  def self.register_console(app : Azu::App, directory : ConsoleDirectory, fleet : FleetTelemetry, sessions : BrowserSessions) : Nil
    app.router.get "/v1/console/session", ConsoleEndpoint.new(directory, fleet, "session", sessions)
    app.router.post "/v1/console/session", ConsoleEndpoint.new(directory, fleet, "session", sessions)
    app.router.delete "/v1/console/session", ConsoleEndpoint.new(directory, fleet, "session", sessions)
    app.router.get "/v1/organizations", ConsoleEndpoint.new(directory, fleet, "organizations", sessions)
    app.router.get "/v1/environments", ConsoleEndpoint.new(directory, fleet, "environments", sessions)
    app.router.get "/v1/fleet", ConsoleEndpoint.new(directory, fleet, "fleet", sessions)
  end
end
