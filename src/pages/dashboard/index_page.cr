module JoobQUI
  class Dashboard::IndexPage
    include Response
    include Templates::Renderable

    @metrics_service : JoobQPro::MetricsService = JoobQPro::MetricsService.new

    def render
      view data: {
        stats: @metrics_service.global_metrics,
      }
    end
  end
end
