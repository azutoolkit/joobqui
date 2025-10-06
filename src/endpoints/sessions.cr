module JoobQUI
  class Sessions::New
    include Azu::Endpoint(Request, NewPage)
    get "/sessions/new"

    def call : NewPage
      redirect_to = context.request.query_params["redirect_to"]? || "/dashboard"
      NewPage.new(redirect_to)
    end
  end

  class Sessions::CreateRequest
    include Azu::Request

    getter email : String
    getter password : String
    getter redirect_to : String

    def initialize
      @email = ""
      @password = ""
      @redirect_to = "/dashboard"
    end

    validate email, message: "Email is required.", presence: true
    validate password, message: "Password is required.", presence: true
  end

  class Sessions::Create
    include Azu::Endpoint(CreateRequest, Response)

    post "/sessions"

    def call : Response
      if SessionsService.new.create(create_request.email, create_request.password)
        redirect to: create_request.redirect_to, status: 301
      else
        redirect to: "/sessions/new", status: 302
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

      redirect to: "/sessions/new", status: 302
    end
  end
end
