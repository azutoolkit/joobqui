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
      user = principal.as?(Principal) || raise ApiFailure.new(401, "unauthenticated")
      if @action == "session"
        if method.post?
          raise ApiFailure.new(410, "credential_login_retired") if ENV["JOOBQUI_AUTH_MODE"]? == "authly"
          raise ApiFailure.new(403, "human_session_required") if user.kind != "human"
          begin
            body = context.request.body || raise ApiFailure.new(422, "invalid_session_request")
            raise ApiFailure.new(422, "invalid_session_request") unless JSON.parse(body.gets_to_end).as_h.empty?
          rescue JSON::ParseException | TypeCastError
            raise ApiFailure.new(422, "invalid_session_request")
          end
          auth_header = header["Authorization"]?.to_s
          raise ApiFailure.new(401, "unauthenticated") unless auth_header.starts_with?("Bearer ") && (8..8192).includes?(auth_header.bytesize)
          # Issue a separate, scoped browser session; parent expiry/revocation
          # is checked on every request. Logout never revokes automation tokens.
          cookies HTTP::Cookie.new("joobqui.control_session", @sessions.issue(user, auth_header.byte_slice(7)), path: "/", secure: true, http_only: true, samesite: HTTP::Cookie::SameSite::Strict, max_age: 1.hour)
        elsif method.delete?
          @sessions.revoke(cookies["joobqui.control_session"]?.try(&.value).to_s, user)
          cookies HTTP::Cookie.new("joobqui.control_session", "", path: "/", secure: true, http_only: true, samesite: HTTP::Cookie::SameSite::Strict, max_age: 0.seconds)
          return JsonResponse.new("{}")
        end
        JsonResponse.new(@directory.organizations(user))
      elsif @action == "organizations"
        JsonResponse.new(@directory.organizations(user))
      else
        offset = (params.query["offset"]? || "0").to_i?
        raise ApiFailure.new(422, "invalid_offset") unless offset && (0..100000).includes?(offset)
        id = params.query["environment"]?
        environments = id ? [@directory.environment(user, UUID.new(id))] : @directory.environments(user, offset)
        if @action == "environments"
          JsonResponse.new({environments: environments.first(8).map { |row| ConsoleDirectory.present(row) }, next_offset: environments.size > 8 ? offset + 8 : nil}.to_json)
        else
          JsonResponse.new(@fleet.call(user, environments.first(8)))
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
