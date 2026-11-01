module JoobQUI::Api::Resources
  # Worker processes that registered themselves in Redis (heartbeat with a TTL).
  class Workers
    def initialize(workers : -> Array(JoobQ::WorkerInfo))
      @list = Endpoints::Workers::ListEndpoint.new(workers)
    end

    def routes(router : Router) : Nil
      router.get("/workers", summary: "List the registered worker processes", returns: OpenApi.of(Views::Items(JoobQ::WorkerInfo))) { |req| Endpoint.serve(@list, req) }
    end
  end
end
