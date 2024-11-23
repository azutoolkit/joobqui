module JoobQUI
  class Retries::Index
    include Endpoint(Request, IndexPage)
    get "/retries"

    def call : IndexPage
      IndexPage.new
    end
  end
end
