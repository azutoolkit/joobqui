module JoobQUI::ControlPlane
  module ManagementEndpointAction
    private def execute_management(service : TenantManagement?, resource : String, action : String = "read") : JsonResponse
      user = principal.as?(Principal) || raise ApiFailure.new(401, "unauthenticated")
      raw_json = @params.try(&.json) || context.request.body.try(&.gets_to_end) || "{}"
      body = action == "read" ? JSON.parse("{}") : JSON.parse(raw_json.empty? ? "{}" : raw_json)
      id = params.path["id"]? || context.request.path.split('/').last
      JsonResponse.new(service.not_nil!.call(user, resource, action, id, body, params.query))
    rescue JSON::ParseException
      raise ApiFailure.new(422, "invalid_json")
    end
  end

  struct ManagementAccessReadEndpoint
    include Azu::Endpoint(Azu::Request, Json(Views::MemberPage))
    include ManagementEndpointAction

    get "/v1/tenant/access"
    require_role :admin
    require_scopes "console:read"
    summary "List organization members and roles"

    def initialize(@service : TenantManagement?)
    end

    def call : Json(Views::MemberPage)
      Json(Views::MemberPage).new(execute_management(@service, "access", "read"))
    end
  end

  struct ManagementAuditReadEndpoint
    include Azu::Endpoint(Azu::Request, Json(Views::AuditPage))
    include ManagementEndpointAction

    get "/v1/tenant/audit"
    require_role :operator
    require_scopes "console:read"
    summary "Read tenant control plane audit log"

    def initialize(@service : TenantManagement?)
    end

    def call : Json(Views::AuditPage)
      Json(Views::AuditPage).new(execute_management(@service, "audit", "read"))
    end
  end

  struct ManagementSettingsReadEndpoint
    include Azu::Endpoint(Azu::Request, Json(Views::SettingsView))
    include ManagementEndpointAction

    get "/v1/tenant/settings"
    require_role :viewer
    require_scopes "console:read"
    summary "Read organization settings and environment summaries"

    def initialize(@service : TenantManagement?)
    end

    def call : Json(Views::SettingsView)
      Json(Views::SettingsView).new(execute_management(@service, "settings", "read"))
    end
  end

  struct ManagementSecurityReadEndpoint
    include Azu::Endpoint(Azu::Request, Json(Views::SecurityView))
    include ManagementEndpointAction

    get "/v1/tenant/security"
    require_role :viewer
    require_scopes "console:read"
    summary "List organization security tokens"

    def initialize(@service : TenantManagement?)
    end

    def call : Json(Views::SecurityView)
      Json(Views::SecurityView).new(execute_management(@service, "security", "read"))
    end
  end

  struct ManagementAlertsReadEndpoint
    include Azu::Endpoint(Azu::Request, Json(Views::AlertRulePage))
    include ManagementEndpointAction

    get "/v1/tenant/alerts"
    require_role :viewer
    require_scopes "console:read"
    summary "List configured alert rules and recent observations"

    def initialize(@service : TenantManagement?)
    end

    def call : Json(Views::AlertRulePage)
      Json(Views::AlertRulePage).new(execute_management(@service, "alerts", "read"))
    end
  end

  struct ManagementAccessSaveEndpoint
    include Azu::Endpoint(ManagementAccessSaveRequest, Json(Views::EmptyObject))
    include ManagementEndpointAction

    post "/v1/tenant/access"
    require_role :admin
    require_scopes "console:write"
    audit! critical: true
    summary "Grant or update an organization membership role"

    def initialize(@service : TenantManagement?)
    end

    def call : Json(Views::EmptyObject)
      Json(Views::EmptyObject).new(execute_management(@service, "access", "save"))
    end
  end

  struct ManagementAccessRemoveEndpoint
    include Azu::Endpoint(ManagementRequest, Json(Views::EmptyObject))
    include ManagementEndpointAction

    delete "/v1/tenant/access/:id"
    require_role :admin
    require_scopes "console:write"
    audit! critical: true
    summary "Remove a member from the organization"

    def initialize(@service : TenantManagement?)
    end

    def call : Json(Views::EmptyObject)
      Json(Views::EmptyObject).new(execute_management(@service, "access", "remove"))
    end
  end

  struct ManagementSettingsSaveEndpoint
    include Azu::Endpoint(ManagementSettingsSaveRequest, Json(Views::EmptyObject))
    include ManagementEndpointAction

    patch "/v1/tenant/settings"
    require_role :admin
    require_scopes "console:write"
    audit! critical: true
    summary "Update organization settings with optimistic concurrency"

    def initialize(@service : TenantManagement?)
    end

    def call : Json(Views::EmptyObject)
      Json(Views::EmptyObject).new(execute_management(@service, "settings", "save"))
    end
  end

  struct ManagementEnvironmentSettingsEndpoint
    include Azu::Endpoint(ManagementEnvironmentSettingsRequest, Json(Views::EmptyObject))
    include ManagementEndpointAction

    patch "/v1/tenant/settings/environments/:id"
    require_role :admin
    require_scopes "console:write"
    audit! critical: true
    summary "Update environment display name and enabled status"

    def initialize(@service : TenantManagement?)
    end

    def call : Json(Views::EmptyObject)
      Json(Views::EmptyObject).new(execute_management(@service, "settings", "environment"))
    end
  end

  struct ManagementTokenCreateEndpoint
    include Azu::Endpoint(ManagementTokenCreateRequest, Json(Views::CreatedToken))
    include ManagementEndpointAction

    post "/v1/tenant/security/tokens"
    require_role :admin
    require_scopes "console:write"
    audit! critical: true
    summary "Issue a legacy control plane access token"

    def initialize(@service : TenantManagement?)
    end

    def call : Json(Views::CreatedToken)
      Json(Views::CreatedToken).new(execute_management(@service, "security", "create"))
    end
  end

  struct ManagementTokenRevokeEndpoint
    include Azu::Endpoint(ManagementRequest, Json(Views::EmptyObject))
    include ManagementEndpointAction

    delete "/v1/tenant/security/tokens/:id"
    require_role :admin
    require_scopes "console:write"
    audit! critical: true
    summary "Revoke a control plane access token"

    def initialize(@service : TenantManagement?)
    end

    def call : Json(Views::EmptyObject)
      Json(Views::EmptyObject).new(execute_management(@service, "security", "revoke"))
    end
  end

  struct ManagementAlertSaveEndpoint
    include Azu::Endpoint(ManagementAlertSaveRequest, Json(Views::EmptyObject))
    include ManagementEndpointAction

    put "/v1/tenant/alerts/:id"
    require_role :admin
    require_scopes "console:write"
    audit! critical: true
    summary "Create or update an alert rule"

    def initialize(@service : TenantManagement?)
    end

    def call : Json(Views::EmptyObject)
      Json(Views::EmptyObject).new(execute_management(@service, "alerts", "save"))
    end
  end

  struct ManagementAlertRemoveEndpoint
    include Azu::Endpoint(ManagementAlertRemoveRequest, Json(Views::EmptyObject))
    include ManagementEndpointAction

    delete "/v1/tenant/alerts/:id"
    require_role :admin
    require_scopes "console:write"
    audit! critical: true
    summary "Delete an alert rule"

    def initialize(@service : TenantManagement?)
    end

    def call : Json(Views::EmptyObject)
      Json(Views::EmptyObject).new(execute_management(@service, "alerts", "remove"))
    end
  end

  def self.register_management(app : Azu::App, service : TenantManagement)
    configure_auth!(app)
    app.routes do
      endpoint ManagementAccessReadEndpoint.new(service)
      endpoint ManagementAuditReadEndpoint.new(service)
      endpoint ManagementSettingsReadEndpoint.new(service)
      endpoint ManagementSecurityReadEndpoint.new(service)
      endpoint ManagementAlertsReadEndpoint.new(service)
      endpoint ManagementAccessSaveEndpoint.new(service)
      endpoint ManagementAccessRemoveEndpoint.new(service)
      endpoint ManagementSettingsSaveEndpoint.new(service)
      endpoint ManagementEnvironmentSettingsEndpoint.new(service)
      endpoint ManagementTokenCreateEndpoint.new(service)
      endpoint ManagementTokenRevokeEndpoint.new(service)
      endpoint ManagementAlertSaveEndpoint.new(service)
      endpoint ManagementAlertRemoveEndpoint.new(service)
    end
  end
end
