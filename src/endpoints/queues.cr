module JoobQUI
  class Queues::Index
    include Endpoint(Request, IndexPage)
    get "/queues"

    def call : IndexPage
      IndexPage.new
    end
  end

  class Queues::Show
    include Endpoint(Queues::ShowRequest, ShowPage)
    get "/queues/:queue_name"

    def call : ShowPage
      ShowPage.new(show_request.queue_name)
    end
  end
end
