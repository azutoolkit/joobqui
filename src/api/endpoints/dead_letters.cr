module JoobQUI::Api::Endpoints::DeadLetters
  alias Page = Api::Json(Views::Page(Views::DeadLetter))
  alias Outcome = Api::Json(JoobQ::DeadLetterQueue::Outcome)

  # `GET /api/v1/dlq`
  struct ListEndpoint
    include Azu::Endpoint(NoInput, Page)
    include Served

    get "/dlq"
    summary "Page through the dead letters, newest first"

    def initialize(@dead : Resources::DeadLetters)
    end

    def call : Page
      queue = api.text("queue")
      @dead.known!(queue)
      Page.new(@dead.list(queue, Cursor.decode(api.text("cursor")), api.int("limit", 50)))
    end
  end

  # The jids are read loosely so the messages stay the ones the console has always shown.
  struct RedriveRequest
    include Contract

    @[URI::Params::Field(ignore: true)]
    getter jids : JSON::Any?

    def initialize(@jids : JSON::Any? = nil)
    end
  end

  # `POST /api/v1/dlq/redrive`
  struct RedriveEndpoint
    include Azu::Endpoint(RedriveRequest, Outcome)
    include Served

    post "/dlq/redrive"
    summary "Re-drive dead letters back onto their queues"

    def initialize(@dead : Resources::DeadLetters)
    end

    def call : Outcome
      Outcome.new(@dead.redrive(redrive_request.jids, api))
    end
  end

  struct PurgeRequest
    include Contract

    @[URI::Params::Field(ignore: true)]
    getter jids : JSON::Any?
    @[URI::Params::Field(ignore: true)]
    getter all : JSON::Any?
    @[URI::Params::Field(ignore: true)]
    getter queue : JSON::Any?

    def initialize(@jids : JSON::Any? = nil, @all : JSON::Any? = nil, @queue : JSON::Any? = nil)
    end
  end

  # `POST /api/v1/dlq/purge`
  struct PurgeEndpoint
    include Azu::Endpoint(PurgeRequest, Outcome)
    include Served

    post "/dlq/purge"
    summary "Delete dead letters by jid, or all of them (optionally one queue's)"

    def initialize(@dead : Resources::DeadLetters)
    end

    def call : Outcome
      body = purge_request
      Outcome.new(@dead.purge(body.jids, body.all, body.queue, api))
    end
  end
end
