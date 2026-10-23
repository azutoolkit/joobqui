module JoobQUI
  # Signing up happens in the console.
  class Account::New
    include Azu::Endpoint(Request, Response)
    get "/accounts/new"

    def call : Response
      redirect to: "/ui/signup", status: 302
    end
  end
end
