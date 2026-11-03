module JoobQUI::ControlPlane
  struct ConsoleSessionGetEndpoint
    include Azu::Endpoint(Azu::Request, JsonResponse)

    get "/v1/console/session"
    require_role :viewer
    require_scopes "console:read"
    enrolment_exempt!
    summary "Read the active console session and accessible organizations"

    def initialize(@directory : ConsoleDirectory)
    end

    def call : JsonResponse
      user = principal.as?(Principal) || raise ApiFailure.new(401, "unauthenticated")
      JsonResponse.new(@directory.organizations(user))
    end
  end

  struct ConsoleSessionOpenEndpoint
    include Azu::Endpoint(ConsoleSessionOpenRequest, JsonResponse)

    post "/v1/console/session"
    require_role :viewer
    require_scopes "console:read"
    summary "Exchange a human bearer credential for a scoped browser session cookie"

    def initialize(@directory : ConsoleDirectory, @sessions : BrowserSessions)
    end

    def call : JsonResponse
      user = principal.as?(Principal) || raise ApiFailure.new(401, "unauthenticated")
      raise ApiFailure.new(410, "credential_login_retired") if ENV["JOOBQUI_AUTH_MODE"]? == "authly"
      raise ApiFailure.new(403, "human_session_required") if user.kind != "human"
      auth_header = header["Authorization"]?.to_s
      raise ApiFailure.new(401, "unauthenticated") unless auth_header.starts_with?("Bearer ") && (8..8192).includes?(auth_header.bytesize)
      # Issue a separate, scoped browser session; parent expiry/revocation
      # is checked on every request. Logout never revokes automation tokens.
      cookies JoobQUI::SessionCookies.control_session(@sessions.issue(user, auth_header.byte_slice(7)))
      JsonResponse.new(@directory.organizations(user))
    end
  end

  struct ConsoleSessionCloseEndpoint
    include Azu::Endpoint(Azu::Request, JsonResponse)

    delete "/v1/console/session"
    require_role :viewer
    require_scopes "console:write"
    enrolment_exempt!
    audit!
    summary "Revoke the active browser session cookie"

    def initialize(@sessions : BrowserSessions)
    end

    def call : JsonResponse
      user = principal.as?(Principal) || raise ApiFailure.new(401, "unauthenticated")
      @sessions.revoke(cookies[JoobQUI::SessionCookies::CONTROL_SESSION_COOKIE]?.try(&.value).to_s, user)
      cookies JoobQUI::SessionCookies.clear_control_session
      JsonResponse.empty
    end
  end

  alias ConsoleSessionDeleteEndpoint = ConsoleSessionCloseEndpoint

  struct ConsoleOrganizationsEndpoint
    include Azu::Endpoint(Azu::Request, JsonResponse)

    get "/v1/organizations"
    require_role :viewer
    require_scopes "console:read"
    summary "List organizations accessible to the principal"

    def initialize(@directory : ConsoleDirectory)
    end

    def call : JsonResponse
      user = principal.as?(Principal) || raise ApiFailure.new(401, "unauthenticated")
      JsonResponse.new(@directory.organizations(user))
    end
  end

  struct ConsoleEnvironmentsEndpoint
    include Azu::Endpoint(ConsoleRequest, JsonResponse)

    get "/v1/environments"
    require_role :viewer
    require_scopes "console:read"
    summary "List environments in the active organization"

    def initialize(@directory : ConsoleDirectory)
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

    get "/v1/fleet"
    require_role :viewer
    require_scopes "console:read"
    summary "Read aggregated fleet telemetry across organization environments"

    def initialize(@directory : ConsoleDirectory, @fleet : FleetTelemetry)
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
    configure_auth!(app)
    app.routes do
      endpoint ConsoleSessionGetEndpoint.new(directory)
      endpoint ConsoleSessionOpenEndpoint.new(directory, sessions)
      endpoint ConsoleSessionCloseEndpoint.new(sessions)
      endpoint ConsoleOrganizationsEndpoint.new(directory)
      endpoint ConsoleEnvironmentsEndpoint.new(directory)
      endpoint ConsoleFleetEndpoint.new(directory, fleet)
    end
  end
end
