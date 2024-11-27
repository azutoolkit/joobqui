module JoobQUI
  class Dashboard::IndexPage
    include Response
    include Templates::Renderable

    @metrics_service : JoobQ::MetricsService = JoobQ::MetricsService.new

    def render
      view data: {
        stats: @metrics_service.global_metrics,
      }
    end
  end
end
