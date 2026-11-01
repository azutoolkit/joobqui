module JoobQUI::Api::Endpoints::Governance
  # `GET /api/v1/users/:id/export`
  struct ExportEndpoint
    include Azu::Endpoint(NoInput, Json(AccountExport))
    include Served

    def initialize(@governance : Resources::Governance)
    end

    def call : Json(AccountExport)
      Json(AccountExport).new(@governance.export(api, account_id))
    end

    private def account_id : Int64
      params["id"].to_i64? || raise NotFound.new("No such account")
    end
  end

  # `POST /api/v1/users/:id/erase`
  struct EraseEndpoint
    include Azu::Endpoint(NoInput, Json(Erased))
    include Served

    def initialize(@governance : Resources::Governance)
    end

    def call : Json(Erased)
      Api.require_admin_session(api.principal)
      id = params["id"].to_i64? || raise NotFound.new("No such account")
      Json(Erased).new(@governance.erase(api, id))
    end
  end
end
