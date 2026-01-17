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
    include Azu::Endpoint(Request, Response)
    get "/accounts/:id"

    def call : Response
      account_id = params["id"].to_i64?

      if account_id.nil? || account_id <= 0
        redirect to: "/dashboard", status: 302
      else
        ShowPage.new(account_id)
      end
    end
  end

  class Account::Current
    include Azu::Endpoint(Request, Response)
    get "/account"

    def call : Response
      current_session = JoobQUI.session.current_session.data

      if current_session.authenticated?
        account_id = current_session.user_id.not_nil!
        redirect to: "/accounts/#{account_id}", status: 302
      else
        redirect to: "/sessions/new", status: 302
      end
    end
  end

  class Account::CreateEndpoint
    include Azu::Endpoint(Account::CreateRequest, Azu::Response)

    post "/accounts"

    def call : Azu::Response
      account = AccountService.new.create(create_request)
      redirect to: "/sessions/new", status: 302
    rescue e : AccountService::Error
      redirect to: "/accounts/new", status: 302
    end
  end
end
