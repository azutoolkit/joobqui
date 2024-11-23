module JoobQUI
  class Processing::Index
    include Endpoint(Request, IndexPage)
    get "/processing"

    def call : IndexPage
      IndexPage.new
    end
  end
end
