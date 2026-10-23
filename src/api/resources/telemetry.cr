module JoobQUI::Api::Resources
  # Headline numbers, the throughput chart and job run-time percentiles (in milliseconds; `p99_ms` is null
  # while no job has run in the last minute, and a window with no jobs has empty series).
  class Telemetry
    def initialize(@sampler : Api::Telemetry::Sampler, @latency : Api::Telemetry::LatencySampler,
                   @workflows : JoobQPro::Workflows::Store, @dead : JoobQ::DeadLetterQueue,
                   @workers : -> Array(JoobQ::WorkerInfo))
    end

    def routes(router : Router) : Nil
      router.get("/telemetry/summary") { |req| Response.ok(summary(req.text("window") || "15m")) }
    end

    # Also pushed to the live stream so the console moves without polling.
    def kpis : Views::Kpis
      Views::Kpis.new(@workflows.count(JoobQPro::Workflows::WorkflowStatus::Running),
        @sampler.total_rate.round(1), @workflows.count(JoobQPro::Workflows::WorkflowStatus::Failed),
        @dead.count, @workers.call.size, @latency.latest.try { |(_, _, p99)| p99.round.to_i64 })
    end

    # The newest percentiles, for the live stream.
    def latest_latency : NamedTuple(p50: Float64?, p95: Float64?, p99: Float64?)
      @latency.latest.try { |(p50, p95, p99)| {p50: p50, p95: p95, p99: p99} } || {p50: nil, p95: nil, p99: nil}
    end

    private def summary(window : String) : Views::Telemetry
      Views::Telemetry.new(window, kpis, @sampler.series(window), @latency.series(window))
    end
  end
end
