module JoobQUI
  class Dashboard::IndexPage
    include Response
    include Templates::Renderable

    @metrics_service : JoobQPro::MetricsService = JoobQPro::MetricsService.new

    def render
      global_metrics = @metrics_service.global_metrics
      view data: {
        stats: global_metrics,
      }
    end
  end
end
