module JoobQUI::Api::Endpoints::WorkflowDefinitions
  # `GET /api/v1/workflow-definitions`: a page of the workflow names that can be started.
  struct ListEndpoint
    include Azu::Endpoint(NoInput, Json(Views::WorkflowDefinitionPage))
    include Served

    def initialize(@definitions : Resources::WorkflowDefinitions)
    end

    def call : Json(Views::WorkflowDefinitionPage)
      limit = api.int("limit", Resources::WorkflowDefinitions::DEFAULT_LIMIT, Resources::WorkflowDefinitions::MAX_LIMIT)
      Json(Views::WorkflowDefinitionPage).new(@definitions.page(api.text("q"), limit, api.text("cursor")))
    end
  end
end
