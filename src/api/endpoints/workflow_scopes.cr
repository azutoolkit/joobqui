module JoobQUI::Api::Endpoints::WorkflowScopes
  # The optional `reason` is read by the resource (a value that is not text is ignored, as it always was): the contract only
  # makes the body safe to read.
  struct CancelRequest
    include Contract
  end

  # `POST /api/v1/workflows/:id/scopes/:scope/cancel`
  struct CancelEndpoint
    include Azu::Endpoint(CancelRequest, Azu::Response::Empty)
    include Served
    include WorkflowBody

    def initialize(@scopes : Resources::WorkflowScopes)
    end

    def call : Azu::Response::Empty
      reread_body
      @scopes.cancel(api)
      status 204
      Azu::Response::Empty.new
    end
  end
end
