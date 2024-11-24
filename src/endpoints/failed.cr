module JoobQUI
  class Failed::Index
    include Endpoint(Request, IndexPage)
    get "/failed"

    def call : IndexPage
      IndexPage.new
    end
  end
end
