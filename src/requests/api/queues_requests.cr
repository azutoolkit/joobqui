module JoobQUI::Api::Endpoints::Queues
  struct ResizeRequest
    include Contract

    getter concurrency : Int64

    def initialize(@concurrency : Int64)
    end

    validate concurrency, gte: 1, lte: Resources::Queues::MAX_CONCURRENCY, message: "concurrency must be between 1 and #{Resources::Queues::MAX_CONCURRENCY}"
  end

  # `PUT /queues/:name/throttle`: at most `limit` claims per `period_ms`.
  struct ThrottleRequest
    include Contract

    getter limit : Int64
    getter period_ms : Int64

    def initialize(@limit : Int64, @period_ms : Int64)
    end

    validate limit, gte: QueueThrottles::LIMITS.begin, lte: QueueThrottles::LIMITS.end, message: "limit must be between #{QueueThrottles::LIMITS.begin} and #{QueueThrottles::LIMITS.end}"
    validate period_ms, gte: QueueThrottles::PERIODS_MS.begin, lte: QueueThrottles::PERIODS_MS.end, message: "period_ms must be between #{QueueThrottles::PERIODS_MS.begin} and #{QueueThrottles::PERIODS_MS.end}"
  end
end
