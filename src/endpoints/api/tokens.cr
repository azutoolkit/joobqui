module JoobQUI::Api::Endpoints::Tokens
  alias Listing = Json(Views::Page(ApiToken))

  # `GET /api/v1/tokens`
  struct ListEndpoint
    include Azu::Endpoint(NoInput, Listing)
    include Served

    get "/tokens"
    require_role :admin
    summary "List the API tokens (never the secrets)"

    def initialize(@tokens : Resources::Tokens)
    end

    def call : Listing
      offset = Cursor.decode(api.text("cursor"))
      Listing.new(@tokens.list(offset, api.int("limit", 50)))
    end
  end

  # `name` is the first thing the call reads, so it is a typed field; `role` and `expires_in_days` are checked after the
  # name's own rules, as they always were.
  struct CreateRequest
    include Contract

    getter name : String
    @[URI::Params::Field(ignore: true)] # a JSON body only
    getter role : JSON::Any?
    @[URI::Params::Field(ignore: true)]
    getter expires_in_days : JSON::Any?

    def initialize(@name : String, @role : JSON::Any? = nil, @expires_in_days : JSON::Any? = nil)
    end
  end

  # `POST /api/v1/tokens`: `{name, role, expires_in_days?}`.
  struct CreateEndpoint
    include Azu::Endpoint(CreateRequest, Json(CreatedToken))
    include Served

    post "/tokens"
    require_role :admin
    summary "Create an API token; the secret is shown once, in this answer"
    success_status 201

    def initialize(@tokens : Resources::Tokens)
    end

    def precheck(context : HTTP::Server::Context) : Nil
      Api.require_admin_session(context.joobqui_api_request.not_nil!.principal)
    end

    def call : Json(CreatedToken)
      body = create_request
      name = @tokens.checked_name(body.name.presence || raise Invalid.new("name is required"))
      role = @tokens.checked_role(AdminBody.string(body.role, "role"))
      expires = @tokens.expiry(body.expires_in_days)
      Json(CreatedToken).new(@tokens.create(api, name, role, expires), 201)
    end
  end

  # `DELETE /api/v1/tokens/:id`
  struct RevokeEndpoint
    include Azu::Endpoint(NoInput, Json(ApiToken))
    include Served

    delete "/tokens/:id"
    require_role :admin
    summary "Revoke an API token"

    def initialize(@tokens : Resources::Tokens)
    end

    def call : Json(ApiToken)
      Api.require_admin_session(api.principal)
      id = params["id"].to_i64? || raise NotFound.new("No such token")
      Json(ApiToken).new(@tokens.revoke(api, id))
    end
  end
end
