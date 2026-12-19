module JoobQUI
  # JoobQ Pro in this process. It is part of the `joobq` shard (`require "joobq/pro"`): the workflow engine, batches,
  # rate limits, uniqueness, metrics and alerting are always available, so nothing here asks whether Pro is "on".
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
