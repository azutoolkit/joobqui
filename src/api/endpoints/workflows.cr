require "./workflow_body"

module JoobQUI::Api::Endpoints::Workflows
  alias Listed = Json(Views::Page(Views::WorkflowSummary) | Views::WorkflowSearchPage)
  alias Summary = Json(Views::WorkflowSummary)

  # `GET /api/v1/workflows`: a page of runs, newest first, or the matches of a search by attribute.
  struct ListEndpoint
    include Azu::Endpoint(NoInput, Listed)
    include Served

    def initialize(@workflows : Resources::Workflows)
    end

    def call : Listed
      Listed.new(@workflows.list(api))
    end
  end

  # `POST /api/v1/workflows`: starts a run; a known id answers 200 instead of 201.
  struct StartEndpoint
    include Azu::Endpoint(WorkflowBody::NamedRequest, Summary)
    include Served
    include WorkflowBody::RawBody

    def initialize(@workflows : Resources::Workflows)
    end

    def call : Summary
      summary, created = @workflows.start(named_request.name, raw_body)
      Summary.new(summary, created ? 201 : 200)
    end
  end

  # `GET /api/v1/workflows/:id`
  struct ShowEndpoint
    include Azu::Endpoint(NoInput, Json(Views::WorkflowDetail))
    include Served

    def initialize(@workflows : Resources::Workflows)
    end

    def call : Json(Views::WorkflowDetail)
      Json(Views::WorkflowDetail).new(@workflows.detail(params["id"]))
    end
  end

  # `GET /api/v1/workflows/:id/history`
  struct HistoryEndpoint
    include Azu::Endpoint(NoInput, Json(Views::Items(JoobQPro::Workflows::HistoryEvent)))
    include Served

    def initialize(@workflows : Resources::Workflows)
    end

    def call : Json(Views::Items(JoobQPro::Workflows::HistoryEvent))
      Json(Views::Items(JoobQPro::Workflows::HistoryEvent)).new(@workflows.history(params["id"], api))
    end
  end

  # `POST /api/v1/workflows/:id/signal`
  struct SignalEndpoint
    include Azu::Endpoint(WorkflowBody::NamedRequest, Azu::Response::Empty)
    include Served
    include WorkflowBody::RawBody

    def initialize(@workflows : Resources::Workflows)
    end

    def precheck(context : HTTP::Server::Context) : Nil
      @workflows.known!(context.request.path_params["id"])
    end

    def call : Azu::Response::Empty
      @workflows.signal(params["id"], named_request.name, raw_body["payload"]?)
      status 204
      Azu::Response::Empty.new
    end
  end

  # `POST /api/v1/workflows/:id/query`
  struct QueryEndpoint
    include Azu::Endpoint(WorkflowBody::NamedRequest, Json(NamedTuple(result: JSON::Any)))
    include Served

    def initialize(@workflows : Resources::Workflows)
    end

    def precheck(context : HTTP::Server::Context) : Nil
      @workflows.known!(context.request.path_params["id"])
    end

    def call : Json(NamedTuple(result: JSON::Any))
      Json(NamedTuple(result: JSON::Any)).new({result: @workflows.query(params["id"], named_request.name)})
    end
  end

  # `POST /api/v1/workflows/:id/terminate` and `.../cancel`
  struct EndRunEndpoint
    include Azu::Endpoint(WorkflowBody::OptionalBody, Azu::Response::Empty)
    include Served
    include WorkflowBody::RawBody

    def initialize(@workflows : Resources::Workflows, @cancel : Bool)
    end

    def precheck(context : HTTP::Server::Context) : Nil
      @workflows.known!(context.request.path_params["id"])
    end

    def call : Azu::Response::Empty
      if @cancel
        @workflows.cancel(params["id"], optional_string("reason"))
      else
        @workflows.terminate(params["id"], optional_string("reason"))
      end
      status 204
      Azu::Response::Empty.new
    end
  end

  # `POST /api/v1/workflows/:id/steps/:step/retry`
  struct RetryStepEndpoint
    include Azu::Endpoint(NoInput, Azu::Response::Empty)
    include Served

    def initialize(@workflows : Resources::Workflows)
    end

    def call : Azu::Response::Empty
      @workflows.retry_step(params["id"], params["step"])
      status 204
      Azu::Response::Empty.new
    end
  end

  # `POST /api/v1/workflows/:id/redrive`: a new run from a failed one; asking again answers 200 with the same run.
  struct RedriveEndpoint
    include Azu::Endpoint(NoInput, Summary)
    include Served

    def initialize(@workflows : Resources::Workflows)
    end

    def call : Summary
      summary, created = @workflows.redrive(params["id"])
      Summary.new(summary, created ? 201 : 200)
    end
  end
end
