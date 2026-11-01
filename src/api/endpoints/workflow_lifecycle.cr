require "./workflow_body"

module JoobQUI::Api::Endpoints::WorkflowLifecycle
  # `GET /api/v1/workflows/:id/runs`: the continue-as-new chain a run belongs to.
  struct RunsEndpoint
    include Azu::Endpoint(NoInput, Json(Views::Runs))
    include Served

    def initialize(@lifecycle : Resources::WorkflowLifecycle)
    end

    def call : Json(Views::Runs)
      Json(Views::Runs).new(@lifecycle.runs(params["id"], api.client))
    end
  end

  # `POST /api/v1/workflows/:id/continue-as-new`: the optional `input` is the successor's input.
  struct ContinueEndpoint
    include Azu::Endpoint(WorkflowBody::OptionalBody, Json(Views::WorkflowSummary))
    include Served
    include WorkflowBody::RawBody

    def initialize(@lifecycle : Resources::WorkflowLifecycle)
    end

    def call : Json(Views::WorkflowSummary)
      Json(Views::WorkflowSummary).new(@lifecycle.continue_as_new(params["id"], raw_body["input"]?, api), 201)
    end
  end

  # `POST /api/v1/workflows/:id/replay`: reads no body.
  struct ReplayEndpoint
    include Azu::Endpoint(NoInput, Json(Views::ReplayView))
    include Served

    def initialize(@lifecycle : Resources::WorkflowLifecycle)
    end

    def call : Json(Views::ReplayView)
      Json(Views::ReplayView).new(@lifecycle.replay(params["id"], api))
    end
  end

  # `POST /api/v1/workflows/:id/migrate`: `force` and `dry_run` are optional booleans.
  struct MigrateEndpoint
    include Azu::Endpoint(WorkflowBody::OptionalBody, Json(Views::MigrationView))
    include Served
    include WorkflowBody::RawBody

    def initialize(@lifecycle : Resources::WorkflowLifecycle)
    end

    def call : Json(Views::MigrationView)
      force = optional_flag("force")
      dry_run = optional_flag("dry_run")
      Json(Views::MigrationView).new(@lifecycle.migrate(params["id"], force, dry_run, api))
    end
  end

  # `POST /api/v1/workflows/:id/updates/:name`: 200 with the outcome, or 202 when no answer came in time.
  struct UpdateEndpoint
    include Azu::Endpoint(WorkflowBody::OptionalBody, Json(Views::UpdateOutcome))
    include Served
    include WorkflowBody::RawBody

    def initialize(@lifecycle : Resources::WorkflowLifecycle)
    end

    def call : Json(Views::UpdateOutcome)
      outcome, status = @lifecycle.update(params["id"], params["name"], optional_string("update_id"), raw_body["input"]?, raw_body["timeout_ms"]?, api)
      Json(Views::UpdateOutcome).new(outcome, status)
    end
  end

  # `GET /api/v1/workflows/:id/updates/:update_id`
  struct OutcomeEndpoint
    include Azu::Endpoint(NoInput, Json(Views::UpdateOutcome))
    include Served

    def initialize(@lifecycle : Resources::WorkflowLifecycle)
    end

    def call : Json(Views::UpdateOutcome)
      Json(Views::UpdateOutcome).new(@lifecycle.outcome(params["id"], params["update_id"]))
    end
  end
end
