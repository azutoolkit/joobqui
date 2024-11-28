module JoobQUI
  class Dashboard::Index
    include Endpoint(Request, IndexPage)
    get "/dashboard"

    def call : IndexPage
      IndexPage.new
    end
  end
end
