module JoobQUI
  # JoobQ Pro in this process. From JoobQ 0.9.0 Pro is part of the `joobq` shard (`require "joobq/pro"`) and needs no
  # licence key: the workflow engine, batches, rate limits, uniqueness, metrics and alerting are always available, so
  # nothing here asks whether Pro is "on". (Until 0.8 every Pro entry point raised `JoobQPro::LicenseError` without a
  # key, the startup code built Pro objects conditionally and the Pro-backed routes answered `402 pro_required`.)
  module Pro
    # Starts the JoobQ Pro metrics singleton (its collector, percentile snapshots and alert evaluator) and returns it.
    # Idempotent.
    def self.start_metrics : JoobQPro::Middleware::Metrics
      JoobQPro::Middleware::Metrics.instance
    end

    # The JoobQ Pro metrics middleware. JoobQ builds its pipeline once, when the workers start, so this is added at
    # start in every process; the metrics singleton itself is built at the first job, so a one-off task (which runs
    # no job) starts no collector, percentile or alert loops.
    class Metrics
      include ::JoobQ::Middleware

      @metrics : JoobQPro::Middleware::Metrics?

      def matches?(job : ::JoobQ::Job, queue : ::JoobQ::BaseQueue) : Bool
        true
      end

      def call(job : ::JoobQ::Job, queue : ::JoobQ::BaseQueue, worker_id : String, next_middleware : ->) : Nil
        (@metrics ||= Pro.start_metrics).call(job, queue, worker_id, next_middleware)
      end
    end
  end
end
