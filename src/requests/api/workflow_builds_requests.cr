module JoobQUI::Api::Endpoints::WorkflowBuilds
  # The body of a call whose fields the resource reads itself, in a fixed order (a mistyped value is worded per field):
  # the contract only makes the body safe to read.
  struct BodyRequest
    include Contract
  end

  struct PromoteRequest
    include Contract

    getter workflow : String

    def initialize(@workflow : String)
    end

    validate workflow, presence: true, message: "workflow is required"
  end

  struct RetireRequest
    include Contract

    getter force : Bool?

    def initialize(@force : Bool? = nil)
    end
  end
end
