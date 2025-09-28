module JoobQUI
  class Error::Index
    include Endpoint(Request, IndexPage)
    get "/error"

    def call : IndexPage
      IndexPage.new
    end
  end
end
