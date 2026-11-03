require "azu"
require "../../../config/initializers/cookies"
require "../../responses/control_plane/json_response"
require "../../requests/control_plane/console_requests"
require "../../services/control_plane/console"

module JoobQUI::ControlPlane
  struct ConsoleSessionGetEndpoint
    include Azu::Endpoint(ConsoleRequest, JsonResponse)

    def initialize(@directory : ConsoleDirectory)
    end

    private def check_contract?(request : HTTP::Request) : Bool
      false
    end

    def call : JsonResponse
      user = principal.as?(Principal) || raise ApiFailure.new(401, "unauthenticated")
      JsonResponse.new(@directory.organizations(user))
    end
  end

  struct ConsoleSessionOpenEndpoint
    include Azu::Endpoint(ConsoleRequest, JsonResponse)

    def initialize(@directory : ConsoleDirectory, @sessions : BrowserSessions)
    end

    private def check_contract?(request : HTTP::Request) : Bool
      false
    end

    def call : JsonResponse
      user = principal.as?(Principal) || raise ApiFailure.new(401, "unauthenticated")
      raise ApiFailure.new(410, "credential_login_retired") if ENV["JOOBQUI_AUTH_MODE"]? == "authly"
      raise ApiFailure.new(403, "human_session_required") if user.kind != "human"
      ConsoleRequest.parse_session_open!(context)
      auth_header = header["Authorization"]?.to_s
      raise ApiFailure.new(401, "unauthenticated") unless auth_header.starts_with?("Bearer ") && (8..8192).includes?(auth_header.bytesize)
      # Issue a separate, scoped browser session; parent expiry/revocation
      # is checked on every request. Logout never revokes automation tokens.
      cookies JoobQUI::SessionCookies.control_session(@sessions.issue(user, auth_header.byte_slice(7)))
      JsonResponse.new(@directory.organizations(user))
    end
  end

  struct ConsoleSessionCloseEndpoint
    include Azu::Endpoint(ConsoleRequest, JsonResponse)

    def initialize(@sessions : BrowserSessions)
    end

    private def check_contract?(request : HTTP::Request) : Bool
      false
    end

    def call : JsonResponse
      user = principal.as?(Principal) || raise ApiFailure.new(401, "unauthenticated")
      @sessions.revoke(cookies[JoobQUI::SessionCookies::CONTROL_SESSION_COOKIE]?.try(&.value).to_s, user)
      cookies JoobQUI::SessionCookies.clear_control_session
      JsonResponse.empty
    end
  end

  struct ConsoleOrganizationsEndpoint
    include Azu::Endpoint(ConsoleRequest, JsonResponse)

    def initialize(@directory : ConsoleDirectory)
    end

    private def check_contract?(request : HTTP::Request) : Bool
      false
    end

    def call : JsonResponse
      user = principal.as?(Principal) || raise ApiFailure.new(401, "unauthenticated")
      JsonResponse.new(@directory.organizations(user))
    end
  end

  struct ConsoleEnvironmentsEndpoint
    include Azu::Endpoint(ConsoleRequest, JsonResponse)

    def initialize(@directory : ConsoleDirectory)
    end

    private def check_contract?(request : HTTP::Request) : Bool
      false
    end

    def call : JsonResponse
      user = principal.as?(Principal) || raise ApiFailure.new(401, "unauthenticated")
      req = ConsoleRequest.from_list_query(params.query)
      id = req.environment_uuid
      environments = id ? [@directory.environment(user, id)] : @directory.environments(user, req.offset)
      JsonResponse.new({environments: environments.first(8).map { |row| ConsoleDirectory.present(row) }, next_offset: environments.size > 8 ? req.offset + 8 : nil}.to_json)
    rescue ArgumentError
      raise ApiFailure.new(422, "invalid_environment_request")
    end
  end

  struct ConsoleFleetEndpoint
    include Azu::Endpoint(ConsoleRequest, JsonResponse)

    def initialize(@directory : ConsoleDirectory, @fleet : FleetTelemetry)
    end

    private def check_contract?(request : HTTP::Request) : Bool
      false
    end

    def call : JsonResponse
      user = principal.as?(Principal) || raise ApiFailure.new(401, "unauthenticated")
      req = ConsoleRequest.from_list_query(params.query)
      id = req.environment_uuid
      environments = id ? [@directory.environment(user, id)] : @directory.environments(user, req.offset)
      JsonResponse.new(@fleet.call(user, environments.first(8)))
    rescue ArgumentError
      raise ApiFailure.new(422, "invalid_environment_request")
    end
  end

  def self.register_console(app : Azu::App, directory : ConsoleDirectory, fleet : FleetTelemetry, sessions : BrowserSessions) : Nil
    app.router.get "/v1/console/session", ConsoleSessionGetEndpoint.new(directory)
    app.router.post "/v1/console/session", ConsoleSessionOpenEndpoint.new(directory, sessions)
    app.router.delete "/v1/console/session", ConsoleSessionCloseEndpoint.new(sessions)
    app.router.get "/v1/organizations", ConsoleOrganizationsEndpoint.new(directory)
    app.router.get "/v1/environments", ConsoleEnvironmentsEndpoint.new(directory)
    app.router.get "/v1/fleet", ConsoleFleetEndpoint.new(directory, fleet)
  end
end
