module JoobQUI
  class Queues::Index
    include Endpoint(Request, IndexPage)
    get "/queues"

    def call : IndexPage
      IndexPage.new
    end
  end
end
