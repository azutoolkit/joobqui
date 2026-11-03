module JoobQUI::Api::Endpoints::WorkflowScopes
  # The optional `reason` is read by the resource (a value that is not text is ignored, as it always was): the contract only
  # makes the body safe to read.
  struct CancelRequest
    include Contract
  end
end
