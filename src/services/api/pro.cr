module JoobQUI
  # One place to ask whether this deployment has a valid JoobQ Pro licence, and to build Pro objects without crashing
  # the process when it does not. joobq-pro 0.3.0 enforces the licence inside every Pro entry point: constructing a
  # `Workflows::Client`, `Workflows::Schedules`, `Alerting::AlertManager` or the metrics middleware raises
  # `JoobQPro::LicenseError` when there is no valid key. Core (queues, jobs, DLQ, workers, sessions, metrics scrape)
  # must still boot, so the startup code wraps each Pro construction in `Pro.try`, and the Pro-backed routes answer
  # `402 pro_required` (`Pro.require!`). The verdict is cached offline by joobq-pro; no network call is made.
  module Pro
    Log = ::Log.for("joobqui.pro")

    # True when a valid Pro licence is present (a paid or trial key issued to this licence).
    def self.available? : Bool
      JoobQPro::Licensing.licensed?
    end

    # Why Pro is unavailable (nil when it is available), for the console capabilities payload and log lines.
    def self.unavailable_reason : String?
      return nil if available?
      JoobQPro::Licensing.error.try(&.message) || "no JoobQ Pro licence"
    end

    # Runs the block and returns its value, or nil when Pro is unlicensed (the Pro object's constructor raises
    # `JoobQPro::LicenseError`). Any other error propagates: a licensed-but-broken construction is still a bug.
    def self.try(& : -> T) : T? forall T
      yield
    rescue ex : JoobQPro::LicenseError
      Log.warn { "JoobQ Pro feature unavailable: #{ex.message}" }
      nil
    end

    # Whether this licence covers the metrics feature (percentiles, the metrics collector, alert evaluation).
    def self.metrics? : Bool
      JoobQPro::Licensing.feature_available?("metrics")
    end

    # Starts the joobq-pro metrics singleton (its collector, percentile snapshots and alert evaluator) when the licence
    # covers it, and returns it. Idempotent. Called at start, after the first check-in, and when a worker's key
    # arrives, so a process that gets Pro later evaluates alerts and records metrics from then on. Its loops keep
    # running if the key later lapses (joobq-pro checks the licence when they are built); the Pro routes and new jobs'
    # metrics stop at once.
    def self.start_metrics : JoobQPro::Middleware::Metrics?
      return nil unless metrics?
      Pro.try { JoobQPro::Middleware::Metrics.instance }
    end

    # The JoobQ Pro metrics middleware, always in the job pipeline and active only while the licence covers metrics.
    # JoobQ builds its pipeline once, when the workers start, so a middleware added later would never run: this one is
    # added at start in every process, so a worker that receives its Pro key after it started records metrics from
    # then on (and stops when the key goes).
    class LicensedMetrics
      include ::JoobQ::Middleware

      @metrics : JoobQPro::Middleware::Metrics?

      def matches?(job : ::JoobQ::Job, queue : ::JoobQ::BaseQueue) : Bool
        true
      end

      def call(job : ::JoobQ::Job, queue : ::JoobQ::BaseQueue, worker_id : String, next_middleware : ->) : Nil
        if Pro.metrics? && (metrics = (@metrics ||= Pro.start_metrics))
          metrics.call(job, queue, worker_id, next_middleware)
        else
          next_middleware.call
        end
      end
    end

    # Raises `Api::ProRequired` (402) unless a valid Pro licence is present. Called at the Pro-backed gateway routes
    # and blueprint kinds so a Pro call against an unlicensed deployment fails closed instead of 500ing.
    def self.require! : Nil
      return if available?
      raise Api::ProRequired.new
    end
  end
end
