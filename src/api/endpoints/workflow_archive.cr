module JoobQUI::Api::Endpoints::WorkflowArchive
  # `GET /api/v1/workflow-archive`
  struct ListEndpoint
    include Azu::Endpoint(NoInput, Json(Views::Page(Views::ArchiveItem)))
    include Served

    def initialize(@archive : Resources::WorkflowArchiveRoutes)
    end

    def call : Json(Views::Page(Views::ArchiveItem))
      Json.new(@archive.list(api))
    end
  end

  # `GET /api/v1/workflow-archive/:id`
  struct ShowEndpoint
    include Azu::Endpoint(NoInput, Json(Views::ArchivedRun))
    include Served

    def initialize(@archive : Resources::WorkflowArchiveRoutes)
    end

    def call : Json(Views::ArchivedRun)
      Json.new(@archive.show(api))
    end
  end

  # `POST /api/v1/workflow-archive/:id/replay`
  struct ReplayEndpoint
    include Azu::Endpoint(NoInput, Json(Views::ReplayView))
    include Served

    def initialize(@archive : Resources::WorkflowArchiveRoutes)
    end

    def call : Json(Views::ReplayView)
      Json.new(@archive.replay(api))
    end
  end
end
