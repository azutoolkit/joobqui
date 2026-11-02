module JoobQUI::Api::Endpoints::WorkflowDefinitions
  # `GET /api/v1/workflow-definitions`: a page of the workflow names that can be started.
  struct ListEndpoint
    include Azu::Endpoint(NoInput, Json(Views::WorkflowDefinitionPage))
    include Served

    get "/workflow-definitions"
    summary "Search the workflow names that can be started"
    description "Names registered by this server or a worker, in order, once each whatever their versions; `total` counts the matches. Kept for #{Resources::WorkflowDefinitions::CACHE_FOR.total_seconds.to_i} seconds."

    def initialize(@definitions : Resources::WorkflowDefinitions)
    end

    def call : Json(Views::WorkflowDefinitionPage)
      limit = api.int("limit", Resources::WorkflowDefinitions::DEFAULT_LIMIT, Resources::WorkflowDefinitions::MAX_LIMIT)
      Json(Views::WorkflowDefinitionPage).new(@definitions.page(api.text("q"), limit, api.text("cursor")))
    end
  end
end
