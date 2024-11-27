module JoobQUI
  class Logs::Index
    include Endpoint(Request, IndexPage)
    get "/logs"

    def call : IndexPage
      IndexPage.new
    end
  end
end
