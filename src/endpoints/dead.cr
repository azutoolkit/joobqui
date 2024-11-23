module JoobQUI
  class Dead::Index
    include Endpoint(Request, IndexPage)
    get "/dead"

    def call : IndexPage
      IndexPage.new
    end
  end
end
