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
    include WorkflowBody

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
    include WorkflowBody

    def initialize(@builds : Resources::WorkflowBuilds)
    end

    def call : Json(Views::RunRepinned)
      reread_body
      Json.new(@builds.repin(api))
    end
  end
end
