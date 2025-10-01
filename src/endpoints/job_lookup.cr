module JoobQUI
  class JobLookup::Show
    include Endpoint(JobLookup::ShowRequest, ShowPage)
    get "/api/jobs/:jid"

    def call : ShowPage
      ShowPage.new(show_request.jid)
    end
  end
end
