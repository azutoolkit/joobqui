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

    post "/workflows/:id/scopes/:scope/cancel"
    summary "Cancel one cancellation scope of a running workflow"
    description "Steps of the scope that have not started are cancelled, activities already running are waited for, then its completed steps are compensated. 409 when there is nothing to cancel (the run or the scope has finished, or is already being cancelled); 422 scope_not_cancellable for a shielded scope."
    success_status 204
    include RereadBody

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
