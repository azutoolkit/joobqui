module JoobQUI::Api::Endpoints::WorkflowSchedules
  alias Schedule = Views::WorkflowSchedule

  # The body of a call whose fields the resource reads itself (it checks them in a fixed order, and `create` and `update`
  # also refuse unknown names): the contract only makes the body safe to read (size, JSON object).
  struct BodyRequest
    include Contract
  end

  # `GET /api/v1/workflow-schedules`
  struct ListEndpoint
    include Azu::Endpoint(NoInput, Json(Views::Page(Schedule)))
    include Served

    def initialize(@schedules : Resources::WorkflowSchedules)
    end

    def call : Json(Views::Page(Schedule))
      offset = Cursor.decode(api.text("cursor"))
      Json.new(@schedules.list(offset, api.int("limit", 50)))
    end
  end

  # `GET /api/v1/workflow-schedules/:id`
  struct ShowEndpoint
    include Azu::Endpoint(NoInput, Json(Schedule))
    include Served

    def initialize(@schedules : Resources::WorkflowSchedules)
    end

    def call : Json(Schedule)
      Json.new(@schedules.one(params["id"]))
    end
  end

  # `POST /api/v1/workflow-schedules`
  struct CreateEndpoint
    include Azu::Endpoint(BodyRequest, Json(Schedule))
    include Served
    include WorkflowBody

    def initialize(@schedules : Resources::WorkflowSchedules)
    end

    def call : Json(Schedule)
      reread_body
      Json.new(@schedules.create(api), 201)
    end
  end

  # `PUT /api/v1/workflow-schedules/:id`
  struct UpdateEndpoint
    include Azu::Endpoint(BodyRequest, Json(Schedule))
    include Served
    include WorkflowBody

    def initialize(@schedules : Resources::WorkflowSchedules)
    end

    def call : Json(Schedule)
      reread_body
      Json.new(@schedules.update(api))
    end
  end

  # `DELETE /api/v1/workflow-schedules/:id`
  struct DeleteEndpoint
    include Azu::Endpoint(NoInput, Azu::Response::Empty)
    include Served

    def initialize(@schedules : Resources::WorkflowSchedules)
    end

    def call : Azu::Response::Empty
      @schedules.delete(api)
      status 204
      Azu::Response::Empty.new
    end
  end

  # `POST /api/v1/workflow-schedules/:id/pause` and `.../resume`
  struct PauseEndpoint
    include Azu::Endpoint(NoInput, Json(Schedule))
    include Served

    def initialize(@schedules : Resources::WorkflowSchedules, @paused : Bool)
    end

    def call : Json(Schedule)
      Json.new(@schedules.pause(api, @paused))
    end
  end

  # `POST /api/v1/workflow-schedules/:id/trigger`: `201` when a run was started, `200` when the overlap policy held it back.
  struct TriggerEndpoint
    include Azu::Endpoint(BodyRequest, Json(Views::ScheduleTriggered))
    include Served
    include WorkflowBody

    def initialize(@schedules : Resources::WorkflowSchedules)
    end

    def call : Json(Views::ScheduleTriggered)
      reread_body
      answer, started = @schedules.trigger(api)
      Json.new(answer, started ? 201 : 200)
    end
  end

  # `POST /api/v1/workflow-schedules/:id/backfill`
  struct BackfillEndpoint
    include Azu::Endpoint(BodyRequest, Json(Views::ScheduleBackfilled))
    include Served
    include WorkflowBody

    def initialize(@schedules : Resources::WorkflowSchedules)
    end

    def call : Json(Views::ScheduleBackfilled)
      reread_body
      Json.new(@schedules.backfill(api))
    end
  end

  # `GET /api/v1/workflow-scheduler`
  struct SchedulerEndpoint
    include Azu::Endpoint(NoInput, Json(Views::SchedulerStatus))
    include Served

    def initialize(@schedules : Resources::WorkflowSchedules)
    end

    def call : Json(Views::SchedulerStatus)
      Json.new(@schedules.status)
    end
  end
end
