module JoobQUI::Api::Endpoints::Queues
  struct ResizeRequest
    include Contract

    getter concurrency : Int64

    def initialize(@concurrency : Int64)
    end

    validate concurrency, gte: 1, lte: Resources::Queues::MAX_CONCURRENCY, message: "concurrency must be between 1 and #{Resources::Queues::MAX_CONCURRENCY}"
  end
end
