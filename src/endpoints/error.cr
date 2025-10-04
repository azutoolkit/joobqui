module JoobQUI
  class Error::Index
    include Endpoint(Request, IndexPage)
    get "/error"

    def call : IndexPage
      page = params["page"]?.try(&.to_i?) || 1
      per_page = params["per_page"]?.try(&.to_i?) || 25
      IndexPage.new(page: page, per_page: per_page)
    end
  end
end
