module JoobQUI
  class Delayed::Index
    include Endpoint(Request, IndexPage)
    get "/delayed"

    def call : IndexPage
      IndexPage.new
    end
  end
end
