module JoobQUI
  class Dead::IndexPage
    include Response
    include Templates::Renderable

    @remove = false # Do not remove the job from the dead set
    @queue_name : String = "joobq:dead_letter"
    @metrics_service : JoobQPro::MetricsService = JoobQPro::MetricsService.new

    def render
      view data: {
        dead:  dead,
        stats: @metrics_service.global_metrics,
      }
    end

    private def dead
      JoobQ.store.list_sorted_set_jobs(@queue_name, 1, 1000).map do |job|
        JSON.parse(job)
      end
    end
  end
end
