module JoobQUI
  class Scheduler::Index
    include Endpoint(Request, IndexPage)
    get "/schedules"

    def call : IndexPage
      IndexPage.new
    end
  end
end
