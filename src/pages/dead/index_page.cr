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
      JoobQ.store.fetch_due_jobs(
        current_time: 1.hour.from_now,
        delay_set: @queue_name,
        limit: 1000,
        remove: @remove,
      ).map do |job|
        JSON.parse(job)
      end
    end
  end
end
