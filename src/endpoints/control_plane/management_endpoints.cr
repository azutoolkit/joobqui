require "azu"
require "../../responses/control_plane/json_response"
require "../../requests/control_plane/management_requests"
require "../../services/control_plane/management"

module JoobQUI::ControlPlane
  class ManagementEndpoint
    include Azu::Endpoint(ManagementRequest, JsonResponse)

    def initialize(@service : TenantManagement, @resource : String, @action : String = "read"); end

    private def check_contract?(request : HTTP::Request) : Bool
      false
    end

    def call : JsonResponse
      principal = context.joobqui_principal || raise ApiFailure.new(401, "unauthenticated")
      body = @action == "read" ? JSON.parse("{}") : JSON.parse(context.request.body.try(&.gets_to_end) || "{}")
      id = context.request.path.split('/').last
      JsonResponse.new(@service.call(principal, @resource, @action, id, body, context.request.query_params))
    rescue JSON::ParseException
      raise ApiFailure.new(422, "invalid_json")
    end
  end

  def self.register_management(app : Azu::App, service : TenantManagement)
    %w[access audit settings security alerts].each do |resource|
      app.router.get "/v1/tenant/#{resource}", ManagementEndpoint.new(service, resource)
    end
    app.router.post "/v1/tenant/access", ManagementEndpoint.new(service, "access", "save")
    app.router.delete "/v1/tenant/access/:id", ManagementEndpoint.new(service, "access", "remove")
    app.router.patch "/v1/tenant/settings", ManagementEndpoint.new(service, "settings", "save")
    app.router.patch "/v1/tenant/settings/environments/:id", ManagementEndpoint.new(service, "settings", "environment")
    app.router.post "/v1/tenant/security/tokens", ManagementEndpoint.new(service, "security", "create")
    app.router.delete "/v1/tenant/security/tokens/:id", ManagementEndpoint.new(service, "security", "revoke")
    app.router.put "/v1/tenant/alerts/:id", ManagementEndpoint.new(service, "alerts", "save")
    app.router.delete "/v1/tenant/alerts/:id", ManagementEndpoint.new(service, "alerts", "remove")
  end
end
