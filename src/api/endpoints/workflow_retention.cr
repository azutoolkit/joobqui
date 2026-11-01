module JoobQUI::Api::Endpoints::WorkflowRetention
  # `GET /api/v1/workflow-retention`: whether finished workflows are pruned, and what the last pass did.
  struct ShowEndpoint
    include Azu::Endpoint(NoInput, Json(Views::WorkflowRetention))
    include Served

    def initialize(@retention : Resources::WorkflowRetention)
    end

    def call : Json(Views::WorkflowRetention)
      Json(Views::WorkflowRetention).new(@retention.show)
    end
  end
end
