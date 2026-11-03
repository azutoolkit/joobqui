require "azu"
require "../../responses/control_plane/json_response"
require "../../requests/control_plane/management_requests"
require "../../services/control_plane/management"

module JoobQUI::ControlPlane
  module ManagementEndpointAction
    private def execute_management(service : TenantManagement, resource : String, action : String = "read") : JsonResponse
      user = principal.as?(Principal) || raise ApiFailure.new(401, "unauthenticated")
      body = action == "read" ? JSON.parse("{}") : JSON.parse(context.request.body.try(&.gets_to_end) || "{}")
      id = params.path["id"]? || context.request.path.split('/').last
      JsonResponse.new(service.call(user, resource, action, id, body, params.query))
    rescue JSON::ParseException
      raise ApiFailure.new(422, "invalid_json")
    end
  end

  struct ManagementReadEndpoint
    include Azu::Endpoint(ManagementRequest, JsonResponse)
    include ManagementEndpointAction

    def initialize(@service : TenantManagement, @resource : String)
    end

    private def check_contract?(request : HTTP::Request) : Bool
      false
    end

    def call : JsonResponse
      execute_management(@service, @resource, "read")
    end
  end

  struct ManagementAccessSaveEndpoint
    include Azu::Endpoint(ManagementAccessSaveRequest, JsonResponse)
    include ManagementEndpointAction

    def initialize(@service : TenantManagement)
    end

    private def check_contract?(request : HTTP::Request) : Bool
      false
    end

    def call : JsonResponse
      execute_management(@service, "access", "save")
    end
  end

  struct ManagementAccessRemoveEndpoint
    include Azu::Endpoint(ManagementRequest, JsonResponse)
    include ManagementEndpointAction

    def initialize(@service : TenantManagement)
    end

    private def check_contract?(request : HTTP::Request) : Bool
      false
    end

    def call : JsonResponse
      execute_management(@service, "access", "remove")
    end
  end

  struct ManagementSettingsSaveEndpoint
    include Azu::Endpoint(ManagementSettingsSaveRequest, JsonResponse)
    include ManagementEndpointAction

    def initialize(@service : TenantManagement)
    end

    private def check_contract?(request : HTTP::Request) : Bool
      false
    end

    def call : JsonResponse
      execute_management(@service, "settings", "save")
    end
  end

  struct ManagementEnvironmentSettingsEndpoint
    include Azu::Endpoint(ManagementEnvironmentSettingsRequest, JsonResponse)
    include ManagementEndpointAction

    def initialize(@service : TenantManagement)
    end

    private def check_contract?(request : HTTP::Request) : Bool
      false
    end

    def call : JsonResponse
      execute_management(@service, "settings", "environment")
    end
  end

  struct ManagementTokenCreateEndpoint
    include Azu::Endpoint(ManagementTokenCreateRequest, JsonResponse)
    include ManagementEndpointAction

    def initialize(@service : TenantManagement)
    end

    private def check_contract?(request : HTTP::Request) : Bool
      false
    end

    def call : JsonResponse
      execute_management(@service, "security", "create")
    end
  end

  struct ManagementTokenRevokeEndpoint
    include Azu::Endpoint(ManagementRequest, JsonResponse)
    include ManagementEndpointAction

    def initialize(@service : TenantManagement)
    end

    private def check_contract?(request : HTTP::Request) : Bool
      false
    end

    def call : JsonResponse
      execute_management(@service, "security", "revoke")
    end
  end

  struct ManagementAlertSaveEndpoint
    include Azu::Endpoint(ManagementAlertSaveRequest, JsonResponse)
    include ManagementEndpointAction

    def initialize(@service : TenantManagement)
    end

    private def check_contract?(request : HTTP::Request) : Bool
      false
    end

    def call : JsonResponse
      execute_management(@service, "alerts", "save")
    end
  end

  struct ManagementAlertRemoveEndpoint
    include Azu::Endpoint(ManagementAlertRemoveRequest, JsonResponse)
    include ManagementEndpointAction

    def initialize(@service : TenantManagement)
    end

    private def check_contract?(request : HTTP::Request) : Bool
      false
    end

    def call : JsonResponse
      execute_management(@service, "alerts", "remove")
    end
  end

  def self.register_management(app : Azu::App, service : TenantManagement)
    %w[access audit settings security alerts].each do |resource|
      app.router.get "/v1/tenant/#{resource}", ManagementReadEndpoint.new(service, resource)
    end
    app.router.post "/v1/tenant/access", ManagementAccessSaveEndpoint.new(service)
    app.router.delete "/v1/tenant/access/:id", ManagementAccessRemoveEndpoint.new(service)
    app.router.patch "/v1/tenant/settings", ManagementSettingsSaveEndpoint.new(service)
    app.router.patch "/v1/tenant/settings/environments/:id", ManagementEnvironmentSettingsEndpoint.new(service)
    app.router.post "/v1/tenant/security/tokens", ManagementTokenCreateEndpoint.new(service)
    app.router.delete "/v1/tenant/security/tokens/:id", ManagementTokenRevokeEndpoint.new(service)
    app.router.put "/v1/tenant/alerts/:id", ManagementAlertSaveEndpoint.new(service)
    app.router.delete "/v1/tenant/alerts/:id", ManagementAlertRemoveEndpoint.new(service)
  end
end
