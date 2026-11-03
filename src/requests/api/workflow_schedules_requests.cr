module JoobQUI::Api::Endpoints::WorkflowSchedules
  # The body of a call whose fields the resource reads itself (it checks them in a fixed order, and `create` and `update`
  # also refuse unknown names): the contract only makes the body safe to read (size, JSON object).
  struct BodyRequest
    include Contract
  end
end
