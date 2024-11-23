module JoobQUI
  class Processing::IndexPage
    include Response
    include Templates::Renderable

    @queue_name : String = "joobq:processing"

    def render
      processing = JoobQ.store.list_jobs(
        queue_name: @queue_name,
        page_number: 1,
        page_size: 200
      ).map do |job|
        JSON.parse(job)
      end

      view data: {
        processing: processing
      }
    end
  end
end
