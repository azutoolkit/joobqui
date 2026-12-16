module JoobQUI
  # The JoobQ Pro metrics this server runs: per-queue latency percentiles, the collector and the alert evaluator.
  module Pro
    # Starts the joobq-pro metrics singleton (its collector, percentile snapshots and alert evaluator) and returns it.
    # Idempotent.
    def self.start_metrics : JoobQPro::Middleware::Metrics
      JoobQPro::Middleware::Metrics.instance
    end
  end
end
