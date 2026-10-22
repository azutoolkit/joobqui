module JoobQUI::Api::Resources
  # Headline numbers and the throughput chart. Latency percentiles are not collected yet, so the
  # series are empty and `p99_ms` is null (the capability flag says so).
  class Telemetry
    def initialize(@sampler : Api::Telemetry::Sampler, @workflows : JoobQPro::Workflows::Store,
                   @dead : JoobQ::DeadLetterQueue, @workers : -> Array(JoobQ::WorkerInfo))
    end

    def routes(router : Router) : Nil
      router.get("/telemetry/summary") { |req| Response.ok(summary(req.text("window") || "15m")) }
    end

    # Also pushed to the live stream so the console moves without polling.
    def kpis : Views::Kpis
      Views::Kpis.new(@workflows.count(JoobQPro::Workflows::WorkflowStatus::Running),
        @sampler.total_rate.round(1), @workflows.count(JoobQPro::Workflows::WorkflowStatus::Failed),
        @dead.count, @workers.call.size, nil)
    end

    private def summary(window : String) : Views::Telemetry
      Views::Telemetry.new(window, kpis, @sampler.series(window), Views::Latency.new([] of Views::Series, [] of Views::Series, [] of Views::Series))
    end
  end
end
