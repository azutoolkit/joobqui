module JoobQUI
  class Dead::IndexPage
    include Response
    include Templates::Renderable

    @queue_name : String = "dead"

    def render
      view data: {
        dead: JoobQ.store.list_jobs(queue_name: @queue_name, page_number: 1, page_size: 200)
      }
    end
  end
end
