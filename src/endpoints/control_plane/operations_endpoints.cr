require "azu"
require "../../responses/control_plane/json_response"
require "../../requests/control_plane/operations_requests"
require "../../services/control_plane/operations"

module JoobQUI::ControlPlane
  struct TenantOperationsReadEndpoint
    include Azu::Endpoint(TenantOperationsRequest, JsonResponse)

    def initialize(@service : TenantOperations, @resource : String)
    end

    private def check_contract?(request : HTTP::Request) : Bool
      false
    end

    def call : JsonResponse
      tenant = context.joobqui_tenant || raise ApiFailure.new(401, "unauthenticated")
      JsonResponse.new(@service.read(tenant, @resource, params.query))
    end
  end

  struct TenantOperationsPauseEndpoint
    include Azu::Endpoint(TenantOperationsRequest, JsonResponse)

    def initialize(@service : TenantOperations, @resource : String, @paused : Bool)
    end

    private def check_contract?(request : HTTP::Request) : Bool
      false
    end

    def call : JsonResponse
      tenant = context.joobqui_tenant || raise ApiFailure.new(401, "unauthenticated")
      body = JSON.parse(context.request.body.try(&.gets_to_end) || "{}")
      raise ApiFailure.new(422, "invalid_control_request") unless body.as_h?.try(&.empty?)
      resource_id = params.path["id"]? || context.request.path.split('/')[-2]
      @service.pause(tenant, @resource, resource_id, @paused)
      JsonResponse.new(Views::Ok.new)
    rescue JSON::ParseException
      raise ApiFailure.new(422, "invalid_json")
    end
  end

  class RedriveEndpoint
    include Azu::Endpoint(RedriveRequest, JsonResponse)

    def initialize(@service : TenantOperations); end

    private def check_contract?(request : HTTP::Request) : Bool
      false
    end

    def call : JsonResponse
      tenant = context.joobqui_tenant || raise ApiFailure.new(401, "unauthenticated")
      body = JSON.parse(context.request.body.try(&.gets_to_end) || "{}")
      resource_id = params.path["id"]? || context.request.path.split('/')[-2]
      status_code, response = @service.redrive(tenant, header["Idempotency-Key"]?.to_s, resource_id, body)
      JsonResponse.new(response, status: status_code)
    rescue JSON::ParseException
      raise ApiFailure.new(422, "invalid_json")
    end
  end

  def self.register_operations(app : Azu::App, service : TenantOperations) : Nil
    app.router.post "/v1/environments/:env/dlq/:id/redrive", RedriveEndpoint.new(service)
    TenantOperations::RESOURCES.each do |resource|
      app.router.get "/v1/environments/:env/#{resource}", TenantOperationsReadEndpoint.new(service, resource)
    end
    %w[queues schedules].each do |resource|
      app.router.post "/v1/environments/:env/#{resource}/:id/pause", TenantOperationsPauseEndpoint.new(service, resource, true)
      app.router.post "/v1/environments/:env/#{resource}/:id/resume", TenantOperationsPauseEndpoint.new(service, resource, false)
    end
  end
end
