require "../../requests/api/workflow_body"
require "../../services/api/resources/workflow_bulk" # declares Views::WorkflowBulkResult, which the endpoint answers with

module JoobQUI::Api::Endpoints::WorkflowBulk
  # `POST /api/v1/workflows/bulk`: terminate, cancel, signal or re-drive many runs; one call, one audit event. Every field
  # is checked by the action, in the order the console has always been told about them.
  struct RunEndpoint
    include Azu::Endpoint(WorkflowBody::OptionalBody, Json(Views::WorkflowBulkResult))
    include Served

    post "/workflows/bulk"
    summary "Terminate, cancel, signal or re-drive many workflows at once"
    description "One call, one audit event. Answers what happened to each workflow: succeeded, missing, conflicted (already finished, or not re-drivable) or failed, with reasons."
    include WorkflowBody::RawBody

    def initialize(@bulk : Resources::WorkflowBulk)
    end

    def call : Json(Views::WorkflowBulkResult)
      Json(Views::WorkflowBulkResult).new(@bulk.run(raw_body, api))
    end
  end
end
