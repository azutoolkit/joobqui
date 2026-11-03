module JoobQUI
  # The console is the front door; it asks visitors to sign in when they are not.
  class Main::Index
    include Azu::Endpoint(Request, Response)
    get "/"

    def call : Response
      redirect to: "/ui/", status: 302
    end
  end
end
