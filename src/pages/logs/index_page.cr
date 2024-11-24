module JoobQUI
  class Retries::IndexPage
    include Response
    include Templates::Renderable

    @queue_name : String = "retries"

    def render
      view data: {
        retries: JoobQ.store.list_jobs(queue_name: @queue_name, page_number: 1, page_size: 200),
      }
    end
  end
end
