module JoobQUI::Api::Endpoints::WorkflowArchive
  # `GET /api/v1/workflow-archive`
  struct ListEndpoint
    include Azu::Endpoint(NoInput, Json(Views::Page(Views::ArchiveItem)))
    include Served

    get "/workflow-archive"
    summary "Runs exported to the archive before retention deleted them, newest first"
    description "Paged by position in the directory listing: a run archived meanwhile can shift later pages by one. An entry with unreadable: true has a damaged header and cannot be opened."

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

    get "/workflow-archive/:id"
    summary "An archived run: its final state and a page of its events"
    description "Payloads are masked. A redacted archive keeps no payloads at all. Events are read after_seq, at most limit and about 2 MB at a time; next_after_seq continues."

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

    post "/workflow-archive/:id/replay"
    summary "Replay an archived run's history against the definition registered now"
    description "Changes nothing. A divergence is an answer (ok: false). 409 archive_redacted for a redacted copy, which cannot be replayed."

    def initialize(@archive : Resources::WorkflowArchiveRoutes)
    end

    def call : Json(Views::ReplayView)
      Json.new(@archive.replay(api))
    end
  end
end
