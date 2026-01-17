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

  class Queues::Index
    include Endpoint(Request, IndexPage)
    get "/queues"

    def call : IndexPage
      IndexPage.new
    end
  end

  class Queues::Show
    include Endpoint(Queues::ShowRequest, ShowPage)
    get "/queues/:queue_name"

    def call : ShowPage
      ShowPage.new(show_request.queue_name)
    end
  end

  class Queues::Stop
    include Endpoint(Request, JsonResponse)
    post "/queues/:queue_name/stop"

    @service : QueueService

    def initialize
      @service = QueueService.new
    end

    def call : JsonResponse
      queue_name = URI.decode_www_form(params["queue_name"])
      result = @service.stop_queue(queue_name)

      if result["success"]
        json_data = {
          success: true,
          message: result["message"],
        }.to_json
        JsonResponse.new(200, json_data)
      else
        json_data = {
          success: false,
          message: result["error"],
        }.to_json
        JsonResponse.new(400, json_data)
      end
    end
  end

  class Queues::Start
    include Endpoint(Request, JsonResponse)
    post "/queues/:queue_name/start"

    @service : QueueService

    def initialize
      @service = QueueService.new
    end

    def call : JsonResponse
      queue_name = URI.decode_www_form(params["queue_name"])
      result = @service.start_queue(queue_name)

      if result["success"]
        json_data = {
          success: true,
          message: result["message"],
        }.to_json
        JsonResponse.new(200, json_data)
      else
        json_data = {
          success: false,
          message: result["error"],
        }.to_json
        JsonResponse.new(400, json_data)
      end
    end
  end

  class Queues::Clear
    include Endpoint(Request, JsonResponse)
    delete "/queues/:queue_name/jobs"

    @service : QueueService

    def initialize
      @service = QueueService.new
    end

    def call : JsonResponse
      queue_name = URI.decode_www_form(params["queue_name"])
      result = @service.clear_queue(queue_name)

      if result["success"]
        json_data = {
          success: true,
          message: result["message"],
        }.to_json
        JsonResponse.new(200, json_data)
      else
        json_data = {
          success: false,
          message: result["error"],
        }.to_json
        JsonResponse.new(400, json_data)
      end
    end
  end

  class Queues::RetryJob
    include Endpoint(Request, JsonResponse)
    post "/queues/:queue_name/jobs/:jid/retry"

    @service : QueueService

    def initialize
      @service = QueueService.new
    end

    def call : JsonResponse
      queue_name = URI.decode_www_form(params["queue_name"])
      raw_jid = URI.decode_www_form(params["jid"])
      jid = Validation.validate_jid(raw_jid)

      if jid.nil?
        return JsonResponse.new(400, {success: false, error: "Invalid job ID format"}.to_json)
      end

      result = @service.retry_job(queue_name, jid)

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

  class Queues::DeleteJob
    include Endpoint(Request, JsonResponse)
    delete "/queues/:queue_name/jobs/:jid"

    @service : QueueService

    def initialize
      @service = QueueService.new
    end

    def call : JsonResponse
      queue_name = URI.decode_www_form(params["queue_name"])
      raw_jid = URI.decode_www_form(params["jid"])
      jid = Validation.validate_jid(raw_jid)

      if jid.nil?
        return JsonResponse.new(400, {success: false, error: "Invalid job ID format"}.to_json)
      end

      result = @service.delete_job(queue_name, jid)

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
