module JoobQUI
  class Session::New
    include Endpoint(Request, NewPage)
    get "/signin"

    def call : NewPage
      NewPage.new
    end
  end

  class Session::Create
    include Endpoint(Request, CreatePage)
    post "/signin"

    def call : CreatePage
      create_session
    end
  end

  class Session::Delete
    include Endpoint(Request, Response)
    delete "/signin"

    def call : Response
      # TODO : Delete and redirect
    end
  end
end
