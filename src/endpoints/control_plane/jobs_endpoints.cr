module JoobQUI::ControlPlane
  struct JobsEndpoint
    include Azu::Endpoint(JobRequest, JsonResponse)

    post "/v1/environments/:env/jobs"
    require_role :operator
    require_scopes "console:write"
    audit! critical: true
    summary "Enqueue a job into a tenant environment"
    success_status 202

    def initialize(@service : SubmitJob); end

    def call : JsonResponse
      tenant = context.joobqui_tenant || raise ApiFailure.new(401, "unauthenticated")
      text = @params.try(&.json) || context.request.body.try(&.gets_to_end) || raise ApiFailure.new(422, "invalid_job_request")
      result, response = @service.call(tenant, header["Idempotency-Key"]?.to_s, JSON.parse(text))
      JsonResponse.new(response, status: result)
    rescue JSON::ParseException
      raise ApiFailure.new(422, "invalid_json")
    end
  end
end
