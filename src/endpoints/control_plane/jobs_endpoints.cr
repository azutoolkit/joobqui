require "azu"
require "../../responses/control_plane/json_response"
require "../../requests/control_plane/jobs_requests"
require "../../services/control_plane/jobs"

module JoobQUI::ControlPlane
  struct JobsEndpoint
    include Azu::Endpoint(JobRequest, JobResponse)

    def initialize(@service : SubmitJob); end

    private def check_contract?(request : HTTP::Request) : Bool
      false # SubmitJob validates the bounded original object, including unknown keys.
    end

    def call : JobResponse
      tenant = context.joobqui_tenant || raise ApiFailure.new(401, "unauthenticated")
      body = context.request.body || raise ApiFailure.new(422, "invalid_job_request")
      text = body.gets_to_end
      result, response = @service.call(tenant, context.request.headers["Idempotency-Key"]?.to_s, JSON.parse(text))
      status result
      content_type "application/json"
      JobResponse.new(response)
    rescue JSON::ParseException
      raise ApiFailure.new(422, "invalid_json")
    end
  end
end
