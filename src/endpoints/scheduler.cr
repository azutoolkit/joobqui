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

  class Scheduler::Index
    include Endpoint(Request, IndexPage)
    get "/schedules"

    def call : IndexPage
      IndexPage.new
    end
  end

  class Scheduler::Show
    include Endpoint(Request, ShowPage)
    get "/schedules/:name"

    def call : ShowPage
      name = URI.decode_www_form(params["name"])
      ShowPage.new(name)
    end
  end

  class Scheduler::Run
    include Endpoint(Request, JsonResponse)
    post "/schedules/:name/run"

    @service : Scheduler::RunService

    def initialize
      @service = Scheduler::RunService.new
    end

    def call : JsonResponse
      name = URI.decode_www_form(params["name"])
      result = @service.run_schedule(name)

      if result["success"]
        json_data = {
          success: true,
          message: "Schedule '#{name}' executed successfully",
          job_id:  result["job_id"],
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
end
