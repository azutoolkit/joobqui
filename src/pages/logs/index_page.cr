module JoobQUI
  class Logs::IndexPage
    include Response
    include Templates::Renderable

    def render
      # Get initial log stats
      log_service = LogService.instance
      stats = log_service.log_stats

      view data: {
        initial_stats: stats,
      }
    end
  end
end
