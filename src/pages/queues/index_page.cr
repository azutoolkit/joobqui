module JoobQUI
  class Queues::IndexPage
    include Response
    include Templates::Renderable

    @metrics_service : JoobQPro::MetricsService = JoobQPro::MetricsService.new

    def render
      view data: {
        queues: @metrics_service.all_queue_metrics,
      }
    end
  end
end
