module JoobQUI::Api::Endpoints::Workers
  # `GET /api/v1/workers`: the worker processes that registered themselves in Redis (heartbeat with a TTL).
  struct ListEndpoint
    include Azu::Endpoint(NoInput, Azu::Response::Json(Views::Items(JoobQ::WorkerInfo)))
    include Served

    get "/workers"
    summary "List the registered worker processes"

    def initialize(@workers : -> Array(JoobQ::WorkerInfo))
    end

    def call : Azu::Response::Json(Views::Items(JoobQ::WorkerInfo))
      Azu::Response::Json.new(Views::Items(JoobQ::WorkerInfo).new(@workers.call))
    end
  end
end
