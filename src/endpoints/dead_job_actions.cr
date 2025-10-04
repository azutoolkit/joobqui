module JoobQUI
  # Custom response class for JSON API responses
  class JsonResponse
    include Azu::Response

    def initialize(@status : Int32, @json_data : String)
    end

    def render
      @json_data
    end
  end

  class Dead::Retry
    include Endpoint(Request, JsonResponse)
    post "/dead/:jid/retry"

    @service : JobOperationsService

    def initialize
      @service = JobOperationsService.new
    end

    def call : JsonResponse
      jid = URI.decode_www_form(params["jid"])
      result = @service.retry_job(jid, from_state: "dead")

      if result["success"]
        json_data = {
          success: true,
          message: result["message"],
        }.to_json
        JsonResponse.new(200, json_data)
      else
        json_data = {
          success: false,
          error:   result["error"],
        }.to_json
        JsonResponse.new(400, json_data)
      end
    end
  end

  class Dead::Delete
    include Endpoint(Request, JsonResponse)
    delete "/dead/:jid"

    @service : JobOperationsService

    def initialize
      @service = JobOperationsService.new
    end

    def call : JsonResponse
      jid = URI.decode_www_form(params["jid"])
      result = @service.delete_job(jid, from_state: "dead")

      if result["success"]
        json_data = {
          success: true,
          message: result["message"],
        }.to_json
        JsonResponse.new(200, json_data)
      else
        json_data = {
          success: false,
          error:   result["error"],
        }.to_json
        JsonResponse.new(400, json_data)
      end
    end
  end

  class Dead::Details
    include Endpoint(Request, JsonResponse)
    get "/dead/:jid/details"

    @service : JobOperationsService

    def initialize
      @service = JobOperationsService.new
    end

    def call : JsonResponse
      jid = URI.decode_www_form(params["jid"])
      job_details = @service.get_job_details(jid)

      if job_details
        json_data = job_details.to_json
        JsonResponse.new(200, json_data)
      else
        json_data = {
          success: false,
          error:   "Job not found",
        }.to_json
        JsonResponse.new(404, json_data)
      end
    end
  end
end
