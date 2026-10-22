module JoobQUI::Api::Resources
  # Worker processes that registered themselves in Redis (heartbeat with a TTL).
  class Workers
    def initialize(@workers : -> Array(JoobQ::WorkerInfo))
    end

    def routes(router : Router) : Nil
      router.get("/workers") { |_| Response.ok(Views::Items(JoobQ::WorkerInfo).new(@workers.call)) }
    end
  end
end
