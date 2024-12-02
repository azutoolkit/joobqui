module JoobQUI
  class Sessions::New
    include Azu::Endpoint(Request, NewPage)
    get "/sessions/new"

    def call : NewPage
      NewPage.new
    end
  end

  class Sessions::CreateRequest
    include Azu::Request

    getter email : String
    getter password : String
    getter redirect_to : String = "/dashboard"

    validate email, message: "Param grant_type must be present.", presence: true
    validate password, message: "Param password must be present.", presence: true
  end

  class Sessions::Create
    include Azu::Endpoint(CreateRequest, Response)

    post "/sessions"

    def call : Response
      if SessionsService.new.create(create_request.email, create_request.password)
        redirect to: create_request.redirect_to, status: 301
      else
        redirect to: "/sessions/new", status: 401
      end
    end
  end

  class Sessions::Destroy
    include Azu::Endpoint(Request, Response)

    get "/sessions/destroy"
    delete "/sessions"

    def call : Response
      JoobQUI.session.delete
      context.response.cookies.delete(JoobQUI.session.session_key)
      context.response.cookies.delete(JoobQUI.session.data_key)

      redirect to: New.path.to_s, status: 301
    end
  end
end
