module JoobQUI::Api::Endpoints::WorkerJoin
  alias Token = Api::WorkerJoin::Token
  alias Listing = Json(Views::Items(Token))

  # `GET /api/v1/worker-join-tokens`
  struct ListEndpoint
    include Azu::Endpoint(NoInput, Listing)
    include Served

    get "/worker-join-tokens"
    require_role :admin
    summary "List the join tokens of workers (never the tokens)"

    def initialize(@join : Resources::WorkerJoin)
    end

    ServerSettings.session_only

    def call : Listing
      header "Cache-Control", "no-store"
      Listing.new(@join.list)
    end
  end

  # `POST /api/v1/worker-join-tokens`: `{name, expires_in_days?}`.
  struct CreateEndpoint
    include Azu::Endpoint(CreateRequest, Json(Api::WorkerJoin::Created))
    include Served

    post "/worker-join-tokens"
    require_role :admin
    summary "Create a join token for workers; the token is shown once, in this answer"
    description "A worker started with JOOBQUI_URL and this token fetches the Redis connection, the job payload keys and the settings a worker reads from this server. At most 50 tokens are active at once (409)."
    success_status 201

    def initialize(@join : Resources::WorkerJoin)
    end

    ServerSettings.session_only

    def call : Json(Api::WorkerJoin::Created)
      body = create_request
      header "Cache-Control", "no-store"
      Json(Api::WorkerJoin::Created).new(@join.create(api, body.name, body.expires_in_days), 201)
    end
  end

  # `POST /api/v1/worker-join-tokens/:id/revoke`
  struct RevokeEndpoint
    include Azu::Endpoint(NoInput, Json(Token))
    include Served

    post "/worker-join-tokens/:id/revoke"
    require_role :admin
    summary "Revoke a join token: the workers using it stop at their next check (within about a minute and a half)"

    def initialize(@join : Resources::WorkerJoin)
    end

    ServerSettings.session_only

    def call : Json(Token)
      id = params["id"].to_i64? || raise NotFound.new("No such join token")
      Json(Token).new(@join.revoke(api, id))
    end
  end

  # The bundle, or `304 Not Modified` when the worker's copy (`If-None-Match`) is current.
  struct BundleAnswer
    include Azu::Response

    def initialize(@bundle : Api::WorkerJoin::Bundle, @not_modified : Bool)
    end

    def self.openapi_type : Api::WorkerJoin::Bundle.class
      Api::WorkerJoin::Bundle
    end

    def render : String
      @not_modified ? "" : @bundle.to_json
    end

    def write_to(context : HTTP::Server::Context) : Nil
      context.response.headers["Cache-Control"] = "no-store"
      context.response.headers["ETag"] = @bundle.etag
      if @not_modified
        context.response.status_code = 304
        return
      end
      text = render
      context.response.status_code = 200
      context.response.content_type = "application/json"
      context.response.print(text)
    end
  end

  # `GET /api/v1/worker-join/config`: `Authorization: Bearer jq_join_…`.
  struct ConfigEndpoint
    include Azu::Endpoint(NoInput, BundleAnswer)
    include Served

    get "/worker-join/config"
    public!
    summary "What a worker that joined by token needs: the Redis connection, the job payload keys and the settings a worker reads"
    description "Authenticated by the join token itself (Authorization: Bearer jq_join_…); any token that does not work is 401 invalid_join_token, and failures are throttled per client. Refused over plain HTTP unless the caller is on this host. Answers 304 to an If-None-Match that matches its ETag."

    def initialize(@join : Resources::WorkerJoin)
    end

    def call : BundleAnswer
      @join.config(api)
    end
  end
end
