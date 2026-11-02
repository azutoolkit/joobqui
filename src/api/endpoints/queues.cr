module JoobQUI::Api::Endpoints::Queues
  alias Page = Azu::Response::Json(Views::Items(Views::Queue))

  # `GET /api/v1/queues`
  struct ListEndpoint
    include Azu::Endpoint(NoInput, Page)
    include Served

    get "/queues"
    summary "List the queues with their sizes and workers"

    def initialize(@queues : Resources::Queues)
    end

    def call : Page
      Page.new(Views::Items(Views::Queue).new(@queues.list))
    end
  end

  # `POST /api/v1/queues/:name/pause` and `.../resume`: workers stop (or start again) taking the queue's jobs.
  struct PauseEndpoint
    include Azu::Endpoint(NoInput, Azu::Response::Empty)
    include Served

    success_status 204

    def initialize(@queues : Resources::Queues, @paused : Bool)
    end

    def call : Azu::Response::Empty
      @queues.set_paused(params["name"], @paused)
      status 204
      Azu::Response::Empty.new
    end
  end

  # `POST /api/v1/queues/:name/clear`
  struct ClearEndpoint
    include Azu::Endpoint(NoInput, Azu::Response::Empty)
    include Served

    post "/queues/:name/clear"
    summary "Delete every waiting job of a queue"
    success_status 204

    def initialize(@queues : Resources::Queues)
    end

    def call : Azu::Response::Empty
      @queues.clear(params["name"], api)
      status 204
      Azu::Response::Empty.new
    end
  end

  struct ResizeRequest
    include Contract

    getter concurrency : Int64

    def initialize(@concurrency : Int64)
    end

    validate concurrency, gte: 1, lte: Resources::Queues::MAX_CONCURRENCY, message: "concurrency must be between 1 and #{Resources::Queues::MAX_CONCURRENCY}"
  end

  # `PUT /api/v1/queues/:name/concurrency`
  struct ResizeEndpoint
    include Azu::Endpoint(ResizeRequest, Azu::Response::Empty)
    include Served

    put "/queues/:name/concurrency"
    summary "Ask the workers for a different concurrency on a queue"
    success_status 204

    def initialize(@queues : Resources::Queues)
    end

    def precheck(context : HTTP::Server::Context) : Nil
      @queues.known!(context.request.path_params["name"])
    end

    def call : Azu::Response::Empty
      @queues.resize(params["name"], resize_request.concurrency.to_i)
      status 204
      Azu::Response::Empty.new
    end
  end
end
