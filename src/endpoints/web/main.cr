module JoobQUI
  # The console is the front door; it asks visitors to sign in when they are not.
  class Main::Index
    include Azu::Endpoint(Request, Response)
    get "/"

    def call : Response
      redirect to: "/ui/", status: 302
    end
  end

  # The console has no documentation pages of its own: the documentation is the public site. The old address still
  # answers, so a saved link lands there.
  class Main::Documentation
    include Azu::Endpoint(Request, Response)
    URL = "https://azutoolkit.org/docs/joobqui/"

    get "/documentation"

    def call : Response
      redirect to: URL, status: 302
    end
  end
end
