module JoobQUI::ControlPlane
  struct TenantOperationsReadEndpoint
    include Azu::Endpoint(TenantOperationsRequest, Json(Views::OperationsPage))

    {% for resource in TenantOperations::RESOURCES %}
      get "/v1/environments/:env/{{ resource.id }}"
    {% end %}
    require_role :viewer
    require_scopes "console:read"
    summary "Read tenant environment operational resources"

    def initialize(@service : TenantOperations?)
    end

    def call : Json(Views::OperationsPage)
      tenant = context.joobqui_tenant || raise ApiFailure.new(401, "unauthenticated")
      resource = context.request.path.split('/').last
      Json(Views::OperationsPage).new(@service.not_nil!.read(tenant, resource, params.query))
    end
  end

  struct TenantQueuePauseEndpoint
    include Azu::Endpoint(EmptyOperationRequest, Json(Views::Ok))

    post "/v1/environments/:env/queues/:id/pause"
    require_role :operator
    require_scopes "console:write"
    audit! critical: true
    summary "Pause a tenant queue"

    def initialize(@service : TenantOperations?)
    end

    def call : Json(Views::Ok)
      tenant = context.joobqui_tenant || raise ApiFailure.new(401, "unauthenticated")
      resource_id = params.path["id"]? || context.request.path.split('/')[-2]
      @service.not_nil!.pause(tenant, "queues", resource_id, true)
      Json(Views::Ok).new(Views::Ok.new)
    end
  end

  struct TenantQueueResumeEndpoint
    include Azu::Endpoint(EmptyOperationRequest, Json(Views::Ok))

    post "/v1/environments/:env/queues/:id/resume"
    require_role :operator
    require_scopes "console:write"
    audit! critical: true
    summary "Resume a paused tenant queue"

    def initialize(@service : TenantOperations?)
    end

    def call : Json(Views::Ok)
      tenant = context.joobqui_tenant || raise ApiFailure.new(401, "unauthenticated")
      resource_id = params.path["id"]? || context.request.path.split('/')[-2]
      @service.not_nil!.pause(tenant, "queues", resource_id, false)
      Json(Views::Ok).new(Views::Ok.new)
    end
  end

  struct TenantSchedulePauseEndpoint
    include Azu::Endpoint(EmptyOperationRequest, Json(Views::Ok))

    post "/v1/environments/:env/schedules/:id/pause"
    require_role :operator
    require_scopes "console:write"
    audit! critical: true
    summary "Pause a tenant recurring schedule"

    def initialize(@service : TenantOperations?)
    end

    def call : Json(Views::Ok)
      tenant = context.joobqui_tenant || raise ApiFailure.new(401, "unauthenticated")
      resource_id = params.path["id"]? || context.request.path.split('/')[-2]
      @service.not_nil!.pause(tenant, "schedules", resource_id, true)
      Json(Views::Ok).new(Views::Ok.new)
    end
  end

  struct TenantScheduleResumeEndpoint
    include Azu::Endpoint(EmptyOperationRequest, Json(Views::Ok))

    post "/v1/environments/:env/schedules/:id/resume"
    require_role :operator
    require_scopes "console:write"
    audit! critical: true
    summary "Resume a paused tenant recurring schedule"

    def initialize(@service : TenantOperations?)
    end

    def call : Json(Views::Ok)
      tenant = context.joobqui_tenant || raise ApiFailure.new(401, "unauthenticated")
      resource_id = params.path["id"]? || context.request.path.split('/')[-2]
      @service.not_nil!.pause(tenant, "schedules", resource_id, false)
      Json(Views::Ok).new(Views::Ok.new)
    end
  end

  class TenantOperationsRedriveEndpoint
    include Azu::Endpoint(RedriveRequest, Json(Views::JobEnqueued))

    post "/v1/environments/:env/dlq/:id/redrive"
    require_role :operator
    require_scopes "console:write"
    audit! critical: true
    summary "Redrive a dead-lettered job back into its queue"
    success_status 202

    def initialize(@service : TenantOperations?); end

    def call : Json(Views::JobEnqueued)
      tenant = context.joobqui_tenant || raise ApiFailure.new(401, "unauthenticated")
      raw_json = @params.try(&.json) || context.request.body.try(&.gets_to_end) || "{}"
      body = JSON.parse(raw_json)
      resource_id = params.path["id"]? || context.request.path.split('/')[-2]
      status_code, response = @service.not_nil!.redrive(tenant, header["Idempotency-Key"]?.to_s, resource_id, body)
      Json(Views::JobEnqueued).new(response, status: status_code)
    rescue JSON::ParseException
      raise ApiFailure.new(422, "invalid_json")
    end
  end

  alias RedriveEndpoint = TenantOperationsRedriveEndpoint

  def self.register_operations(app : Azu::App, service : TenantOperations) : Nil
    configure_auth!(app)
    app.routes do
      endpoint TenantOperationsReadEndpoint.new(service)
      endpoint TenantQueuePauseEndpoint.new(service)
      endpoint TenantQueueResumeEndpoint.new(service)
      endpoint TenantSchedulePauseEndpoint.new(service)
      endpoint TenantScheduleResumeEndpoint.new(service)
      endpoint TenantOperationsRedriveEndpoint.new(service)
    end
  end
end
