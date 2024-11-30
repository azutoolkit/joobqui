# src/controllers/endpoints/accounts/create_endpoint.cr

module JoobQUI
  class Account::New
    include Azu::Endpoint(Request, NewPage)
    get "/accounts/new"

    def call : NewPage
      NewPage.new
    end
  end

  class Account::Show
    include Azu::Endpoint(Request, ShowPage)
    get "/accounts/show"

    def call : ShowPage
      ShowPage.new
    end
  end

  class Account::CreateEndpoint
    include Azu::Endpoint(Account::CreateRequest, Azu::Response)

    post "/accounts"

    def call : Azu::Response
      account = AccountService.new.create(create_request)
      redirect to: "/accounts/#{account.id}", status: 201
    rescue e : AccountService::Error
      redirect to: "/accounts/new", status: 400
    end
  end
end
