module JoobQUI
  class Processing::IndexPage
    include Response
    include Templates::Renderable

    @queue_name : String = "joobq:processing:*"
    @metrics_service : JoobQ::MetricsService =  JoobQ::MetricsService.new
    def render
      view data: {
        processing: processing,
        stats:     @metrics_service.global_metrics,
      }
    end

    private def processing
      JoobQ.store.processing_list.map do |job|
        JSON.parse(job)
      end
    end
  end
end
