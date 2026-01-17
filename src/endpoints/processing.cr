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

  class Processing::Index
    include Endpoint(Request, IndexPage)
    get "/processing"

    def call : IndexPage
      page = params["page"]?.try(&.to_i?) || 1
      per_page = params["per_page"]?.try(&.to_i?) || 25
      IndexPage.new(page: page, per_page: per_page)
    end
  end

  class Processing::Retry
    include Endpoint(Request, JsonResponse)
    post "/processing/:jid/retry"

    @service : JobOperationsService

    def initialize
      @service = JobOperationsService.new
    end

    def call : JsonResponse
      raw_jid = URI.decode_www_form(params["jid"])
      jid = Validation.validate_jid(raw_jid)

      if jid.nil?
        return JsonResponse.new(400, {success: false, error: "Invalid job ID format"}.to_json)
      end

      result = @service.retry_job(jid, from_state: "processing")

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

  class Processing::Delete
    include Endpoint(Request, JsonResponse)
    delete "/processing/:jid"

    @service : JobOperationsService

    def initialize
      @service = JobOperationsService.new
    end

    def call : JsonResponse
      raw_jid = URI.decode_www_form(params["jid"])
      jid = Validation.validate_jid(raw_jid)

      if jid.nil?
        return JsonResponse.new(400, {success: false, error: "Invalid job ID format"}.to_json)
      end

      result = @service.delete_job(jid, from_state: "processing")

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
end
