require "../../services/api/resources/schedule_presenter"

module JoobQUI::Api::Endpoints::Schedules
  alias Many = Api::Json(Views::Items(Views::Schedule))
  alias One = Api::Json(Views::Schedule)
  alias RunOutcome = NamedTuple(job_id: String, queue: String, schedule: Views::Schedule)
  alias Started = Api::Json(RunOutcome)

  # `GET /api/v1/schedules`
  struct ListEndpoint
    include Azu::Endpoint(NoInput, Many)
    include Served

    get "/schedules"
    summary "List the configured schedules"

    def initialize(@schedules : Resources::Schedules)
    end

    def call : Many
      Many.new(@schedules.list)
    end
  end

  # `GET /api/v1/schedules/:id`
  struct ShowEndpoint
    include Azu::Endpoint(NoInput, One)
    include Served

    get "/schedules/:id"
    summary "Show one schedule"

    def initialize(@schedules : Resources::Schedules)
    end

    def call : One
      One.new(@schedules.show(params["id"]))
    end
  end

  # `POST /api/v1/schedules/:id/pause`
  struct PauseEndpoint
    include Azu::Endpoint(NoInput, One)
    include Served

    post "/schedules/:id/pause"
    summary "Pause a schedule"

    def initialize(@schedules : Resources::Schedules)
    end

    def call : One
      One.new(@schedules.pause(params["id"], api.principal.name))
    end
  end

  # `POST /api/v1/schedules/:id/resume`
  struct ResumeEndpoint
    include Azu::Endpoint(NoInput, One)
    include Served

    post "/schedules/:id/resume"
    summary "Resume a paused schedule"

    def initialize(@schedules : Resources::Schedules)
    end

    def call : One
      One.new(@schedules.resume(params["id"]))
    end
  end

  # `POST /api/v1/schedules/:id/run`: answers 202 with the job that was enqueued.
  struct RunEndpoint
    include Azu::Endpoint(NoInput, Started)
    include Served

    post "/schedules/:id/run"
    summary "Enqueue one run of a schedule now"

    def initialize(@schedules : Resources::Schedules)
    end

    def call : Started
      Started.new(@schedules.run(params["id"], api.principal.name), 202)
    end
  end
end
