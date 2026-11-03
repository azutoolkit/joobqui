module JoobQUI::Api::Endpoints::WorkflowBody
  # A call whose body is optional or carries fields that are checked by the action itself: it must be a JSON object (or
  # empty), nothing more. The fields are read from `api.object`, as the actions have always read them.
  struct OptionalBody
    include Contract
  end

  # A body with a required, non-blank `name` (the name of a workflow, a signal or a query).
  struct NamedRequest
    include Contract

    getter name : String

    def initialize(@name : String)
    end

    validate name, match: /\S/, message: "name is required"
  end
end
