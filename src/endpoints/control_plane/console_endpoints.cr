module JoobQUI::ControlPlane
  struct ConsoleSessionGetEndpoint
    include Azu::Endpoint(Azu::Request, Json(Views::OrganizationList))

    get "/v1/console/session"
    require_role :viewer
    require_scopes "console:read"
    enrolment_exempt!
    summary "Read the active console session and accessible organizations"

    def initialize(@directory : ConsoleDirectory?)
    end

    def call : Json(Views::OrganizationList)
      user = principal.as?(Principal) || raise ApiFailure.new(401, "unauthenticated")
      Json(Views::OrganizationList).new(@directory.not_nil!.organizations(user))
    end
  end

  struct ConsoleSessionOpenEndpoint
    include Azu::Endpoint(ConsoleSessionOpenRequest, Json(Views::OrganizationList))

    post "/v1/console/session"
    require_role :viewer
    require_scopes "console:read"
    summary "Exchange a human bearer credential for a scoped browser session cookie"

    def initialize(@directory : ConsoleDirectory?, @sessions : BrowserSessions?)
    end

    def call : Json(Views::OrganizationList)
      user = principal.as?(Principal) || raise ApiFailure.new(401, "unauthenticated")
      raise ApiFailure.new(410, "credential_login_retired") if ENV["JOOBQUI_AUTH_MODE"]? == "authly"
      raise ApiFailure.new(403, "human_session_required") if user.kind != "human"
      auth_header = header["Authorization"]?.to_s
      raise ApiFailure.new(401, "unauthenticated") unless auth_header.starts_with?("Bearer ") && (8..8192).includes?(auth_header.bytesize)
      # Issue a separate, scoped browser session; parent expiry/revocation
      # is checked on every request. Logout never revokes automation tokens.
      cookies JoobQUI::SessionCookies.control_session(@sessions.not_nil!.issue(user, auth_header.byte_slice(7)))
      Json(Views::OrganizationList).new(@directory.not_nil!.organizations(user))
    end
  end

  struct ConsoleSessionCloseEndpoint
    include Azu::Endpoint(Azu::Request, Json(Views::EmptyObject))

    delete "/v1/console/session"
    require_role :viewer
    require_scopes "console:write"
    enrolment_exempt!
    audit!
    summary "Revoke the active browser session cookie"

    def initialize(@sessions : BrowserSessions?)
    end

    def call : Json(Views::EmptyObject)
      user = principal.as?(Principal) || raise ApiFailure.new(401, "unauthenticated")
      @sessions.not_nil!.revoke(cookies[JoobQUI::SessionCookies::CONTROL_SESSION_COOKIE]?.try(&.value).to_s, user)
      cookies JoobQUI::SessionCookies.clear_control_session
      Json(Views::EmptyObject).empty
    end
  end

  alias ConsoleSessionDeleteEndpoint = ConsoleSessionCloseEndpoint

  struct ConsoleOrganizationsEndpoint
    include Azu::Endpoint(Azu::Request, Json(Views::OrganizationList))

    get "/v1/organizations"
    require_role :viewer
    require_scopes "console:read"
    summary "List organizations accessible to the principal"

    def initialize(@directory : ConsoleDirectory?)
    end

    def call : Json(Views::OrganizationList)
      user = principal.as?(Principal) || raise ApiFailure.new(401, "unauthenticated")
      Json(Views::OrganizationList).new(@directory.not_nil!.organizations(user))
    end
  end

  def self.register_console(app : Azu::App, directory : ConsoleDirectory, sessions : BrowserSessions) : Nil
    configure_auth!(app)
    app.routes do
      endpoint ConsoleSessionGetEndpoint.new(directory)
      endpoint ConsoleSessionOpenEndpoint.new(directory, sessions)
      endpoint ConsoleSessionCloseEndpoint.new(sessions)
      endpoint ConsoleOrganizationsEndpoint.new(directory)
    end
  end
end
