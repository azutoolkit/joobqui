require "azu"
require "../../responses/control_plane/json_response"
require "../../requests/control_plane/operations_requests"
require "../../services/control_plane/operations"

module JoobQUI::ControlPlane
  class TenantOperationsEndpoint
    include Azu::Endpoint(TenantOperationsRequest, JsonResponse)

    def initialize(@service : TenantOperations, @resource : String, @paused : Bool? = nil); end

    private def check_contract?(request : HTTP::Request) : Bool
      false
    end

    def call : JsonResponse
      tenant = context.joobqui_tenant || raise ApiFailure.new(401, "unauthenticated")
      unless @paused.nil?
        body = JSON.parse(context.request.body.try(&.gets_to_end) || "{}")
        raise ApiFailure.new(422, "invalid_control_request") unless body.as_h?.try(&.empty?)
      end
      resource_id = params.path["id"]? || context.request.path.split('/')[-2]
      response = if paused = @paused
                   @service.pause(tenant, @resource, resource_id, paused)
                   {ok: true}.to_json
                 elsif @paused == false
                   @service.pause(tenant, @resource, resource_id, false)
                   {ok: true}.to_json
                 else
                   @service.read(tenant, @resource, params.query).to_json
                 end
      JsonResponse.new(response)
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
      app.router.get "/v1/environments/:env/#{resource}", TenantOperationsEndpoint.new(service, resource)
    end
    %w[queues schedules].each do |resource|
      app.router.post "/v1/environments/:env/#{resource}/:id/pause", TenantOperationsEndpoint.new(service, resource, true)
      app.router.post "/v1/environments/:env/#{resource}/:id/resume", TenantOperationsEndpoint.new(service, resource, false)
    end
  end
end
