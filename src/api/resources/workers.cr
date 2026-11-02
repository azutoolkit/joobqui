module JoobQUI::Api::Resources
  # Worker processes that registered themselves in Redis (heartbeat with a TTL).
  class Workers
    def initialize(workers : -> Array(JoobQ::WorkerInfo))
      @list = Endpoints::Workers::ListEndpoint.new(workers)
    end

    def routes(router : Azu::Router) : Nil
      router.endpoint(@list, prefix: Handler::PREFIX)
    end
  end
end
