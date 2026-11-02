module JoobQUI::Api::Endpoints::WorkflowBuilds
  # The body of a call whose fields the resource reads itself, in a fixed order (a mistyped value is worded per field):
  # the contract only makes the body safe to read.
  struct BodyRequest
    include Contract
  end

  # `GET /api/v1/workflow-builds`
  struct ListEndpoint
    include Azu::Endpoint(NoInput, Json(Views::BuildSets))
    include Served

    get "/workflow-builds"
    summary "The worker build sets, what is pinned to each and whether workers are alive"

    def initialize(@builds : Resources::WorkflowBuilds)
    end

    def call : Json(Views::BuildSets)
      Json.new(@builds.list(api))
    end
  end

  # `GET /api/v1/workflow-builds/pinned`
  struct PinnedEndpoint
    include Azu::Endpoint(NoInput, Json(Views::Items(Views::PinnedBuild)))
    include Served

    get "/workflow-builds/pinned"
    summary "How many open runs are pinned to each build set"
    description "Only sets that still hold runs. Drain a set, then stop its workers."

    def initialize(@builds : Resources::WorkflowBuilds)
    end

    def call : Json(Views::Items(Views::PinnedBuild))
      Json.new(@builds.pinned(api))
    end
  end

  struct PromoteRequest
    include Contract

    getter workflow : String

    def initialize(@workflow : String)
    end

    validate workflow, presence: true, message: "workflow is required"
  end

  # `POST /api/v1/workflow-builds/:build/promote`
  struct PromoteEndpoint
    include Azu::Endpoint(PromoteRequest, Json(Views::BuildPromoted))
    include Served

    post "/workflow-builds/:build/promote"
    require_role :admin
    summary "Start new runs of a workflow on a build"
    description "Runs already open keep their pin. Upgrade every process before the first promote: older ones cannot read the re-pin event."

    def initialize(@builds : Resources::WorkflowBuilds)
    end

    def call : Json(Views::BuildPromoted)
      Json.new(@builds.promote(api, promote_request.workflow))
    end
  end

  struct RetireRequest
    include Contract

    getter force : Bool?

    def initialize(@force : Bool? = nil)
    end
  end

  # `POST /api/v1/workflow-builds/:build/retire`
  struct RetireEndpoint
    include Azu::Endpoint(RetireRequest, Azu::Response::Empty)
    include Served

    post "/workflow-builds/:build/retire"
    require_role :admin
    summary "Retire a build for good"
    description "Refused (409 build_in_use) while the build is the last of its set and the set is some workflow's default or has pinned runs, unless force. Cannot be undone."
    success_status 204

    def initialize(@builds : Resources::WorkflowBuilds)
    end

    def call : Azu::Response::Empty
      @builds.retire(api, retire_request.force || false)
      status 204
      Azu::Response::Empty.new
    end
  end

  # `POST /api/v1/workflow-builds/:build/repin`
  struct DrainEndpoint
    include Azu::Endpoint(BodyRequest, Json(Views::BuildDrained))
    include Served

    post "/workflow-builds/:build/repin"
    require_role :admin
    summary "Move the open runs pinned to a build set onto another build"
    description "Moves at most limit runs (up to #{Resources::WorkflowBuilds::MAX_DRAIN}). skipped counts runs that stayed (their workflow has no default build); call again only while moved is above 0. Without to, each run goes to its workflow's default build."
    include RereadBody

    def initialize(@builds : Resources::WorkflowBuilds)
    end

    # The build id is checked before the body is read.
    def precheck(context : HTTP::Server::Context) : Nil
      @builds.valid_build!(context.request.path_params["build"])
    end

    def call : Json(Views::BuildDrained)
      reread_body
      Json.new(@builds.drain(api))
    end
  end

  # `POST /api/v1/workflows/:id/repin`
  struct RepinEndpoint
    include Azu::Endpoint(BodyRequest, Json(Views::RunRepinned))
    include Served

    post "/workflows/:id/repin"
    require_role :admin
    summary "Pin an open run to another build"
    description "The chain's open run is the one that moves. Without build, the workflow's default build; with cascade the children it waits for move too."
    include RereadBody

    def initialize(@builds : Resources::WorkflowBuilds)
    end

    def call : Json(Views::RunRepinned)
      reread_body
      Json.new(@builds.repin(api))
    end
  end
end
