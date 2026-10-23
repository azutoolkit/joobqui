module JoobQUI::Api::Resources
  # Headline numbers, the throughput chart and job run-time percentiles (in milliseconds; `p99_ms` is null
  # while no job has run in the last minute, and a window with no jobs has empty series).
  class Telemetry
    def initialize(@sampler : Api::Telemetry::Sampler, @latency : Api::Telemetry::LatencySampler,
                   @workflows : JoobQPro::Workflows::Store, @dead : JoobQ::DeadLetterQueue,
                   @workers : -> Array(JoobQ::WorkerInfo))
    end

    def routes(router : Router) : Nil
      router.get("/telemetry/summary", summary: "Headline numbers, throughput and latency percentiles", returns: OpenApi.of(Views::Telemetry),
        query: {"window" => "How far back, e.g. 15m", "queue" => "Latency of one queue"}) { |req| Response.ok(summary(req.text("window") || "15m", req.text("queue"))) }
    end

    # Also pushed to the live stream so the console moves without polling.
    def kpis(queue : String? = nil) : Views::Kpis
      Views::Kpis.new(@workflows.count(JoobQPro::Workflows::WorkflowStatus::Running),
        @sampler.total_rate.round(1), @workflows.count(JoobQPro::Workflows::WorkflowStatus::Failed),
        @dead.count, @workers.call.size, @latency.latest(queue).try { |(_, _, p99)| p99.round.to_i64 })
    end

    # The newest percentiles, for the live stream.
    def latest_latency : NamedTuple(p50: Float64?, p95: Float64?, p99: Float64?)
      @latency.latest.try { |(p50, p95, p99)| {p50: p50, p95: p95, p99: p99} } || {p50: nil, p95: nil, p99: nil}
    end

    # The newest percentiles of each queue that ran a job in the last minute, for the live stream.
    def latest_latency_by_queue : Hash(String, NamedTuple(p50: Float64, p95: Float64, p99: Float64))
      @latency.latest_by_queue.transform_values { |(p50, p95, p99)| {p50: p50, p95: p95, p99: p99} }
    end

    # With a `queue`, the latency series and `kpis.p99_ms` are that queue's (empty for one that ran nothing);
    # the throughput and the other numbers stay for the whole system. The parts are read one after another, so a
    # sample taken in between can leave the headline number one tick ahead of the series.
    private def summary(window : String, queue : String?) : Views::Telemetry
      Views::Telemetry.new(window, kpis(queue), @sampler.series(window), @latency.series(window, queue), queue, @latency.queues)
    end
  end
end
