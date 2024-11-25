module JoobQUI
  class Processing::IndexPage
    include Response
    include Templates::Renderable

    @queue_name : String = "joobq:processing:*"

    def render
      view data: {
        processing: processing,
        stats:      JoobQ.statistics,
      }
    end

    private def processing
      JoobQ.store.processing_list.map do |job|
        JSON.parse(job)
      end
    end
  end
end
