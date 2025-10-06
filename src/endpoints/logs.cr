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

  class Logs::Index
    include Endpoint(Request, IndexPage)
    get "/logs"

    def call : IndexPage
      IndexPage.new
    end
  end

  class Logs::Api
    include Endpoint(Request, JsonResponse)
    get "/api/logs"

    def call : JsonResponse
      page = params["page"]?.try(&.to_i) || 1
      search = params["search"]?

      log_service = LogService.instance
      result = log_service.read_logs(page, search)

      JsonResponse.new(200, result.to_json)
    end
  end

  class Logs::Stats
    include Endpoint(Request, JsonResponse)
    get "/api/logs/stats"

    def call : JsonResponse
      log_service = LogService.instance
      stats = log_service.log_stats

      JsonResponse.new(200, stats.to_json)
    end
  end

  class Logs::Clear
    include Endpoint(Request, JsonResponse)
    delete "/api/logs"

    def call : JsonResponse
      log_service = LogService.instance
      log_service.clear_logs

      JsonResponse.new(200, {"message" => "Logs cleared successfully"}.to_json)
    end
  end
end
