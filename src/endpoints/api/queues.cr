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

  # `PUT /api/v1/queues/:name/throttle`: a throttle for a queue the JoobQ configuration does not define.
  struct ThrottleEndpoint
    include Azu::Endpoint(ThrottleRequest, Azu::Response::Empty)
    include Served

    put "/queues/:name/throttle"
    summary "Throttle a queue that only SDK workers serve: at most limit claims per period_ms"
    description "Applied by the SDK gateway when it hands out tasks, cluster-wide. 409 for a queue the JoobQ configuration throttles."
    success_status 204

    def initialize(@queues : Resources::Queues)
    end

    def precheck(context : HTTP::Server::Context) : Nil
      @queues.known!(context.request.path_params["name"])
    end

    def call : Azu::Response::Empty
      @queues.throttle(params["name"], throttle_request.limit.to_i, throttle_request.period_ms, api)
      status 204
      Azu::Response::Empty.new
    end
  end

  # `DELETE /api/v1/queues/:name/throttle`
  struct UnthrottleEndpoint
    include Azu::Endpoint(NoInput, Azu::Response::Empty)
    include Served

    delete "/queues/:name/throttle"
    summary "Remove the throttle set on a queue from the console or the API"
    description "Idempotent; also for a queue no worker serves any more."
    success_status 204

    def initialize(@queues : Resources::Queues)
    end

    def call : Azu::Response::Empty
      @queues.unthrottle(params["name"], api)
      status 204
      Azu::Response::Empty.new
    end
  end
end
