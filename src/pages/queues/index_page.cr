module JoobQUI
  class Queues::IndexPage
    include Response
    include Templates::Renderable

    @metrics_service : JoobQ::MetricsService = JoobQ::MetricsService.new

    def render
      view data: {
        queues: @metrics_service.all_queue_metrics,
      }
    end
  end
end
