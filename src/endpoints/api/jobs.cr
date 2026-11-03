require "../../responses/api/job_views"

module JoobQUI::Api::Endpoints::Jobs
  alias Page = Api::Json(Views::JobPage)
  alias One = Api::Json(Views::Job)
  alias Outcome = Api::Json(Views::JobOutcome)

  # `GET /api/v1/queues/:name/jobs`: a queue's waiting jobs.
  struct QueueJobsEndpoint
    include Azu::Endpoint(NoInput, Page)
    include Served

    get "/queues/:name/jobs"
    summary "Page through a queue's waiting jobs"

    def initialize(@jobs : Resources::Jobs)
    end

    def call : Page
      queue = params["name"]
      state = JobState::Waiting
      @jobs.scope!(state, queue)
      Page.new(@jobs.page(state, queue, Cursor.decode(api.text("cursor")), api.int("limit", 50)))
    end
  end

  # `GET /api/v1/jobs?state=&queue=`
  struct ListEndpoint
    include Azu::Endpoint(NoInput, Page)
    include Served

    get "/jobs"
    summary "Page through jobs in one state, optionally of one queue"

    def initialize(@jobs : Resources::Jobs)
    end

    def call : Page
      state = @jobs.state(api.text("state"))
      queue = api.text("queue")
      @jobs.scope!(state, queue)
      Page.new(@jobs.page(state, queue, Cursor.decode(api.text("cursor")), api.int("limit", 50)))
    end
  end

  # `GET /api/v1/jobs/:jid`
  struct ShowEndpoint
    include Azu::Endpoint(NoInput, One)
    include Served

    get "/jobs/:jid"
    summary "Find a job by its jid"

    def initialize(@jobs : Resources::Jobs)
    end

    def call : One
      One.new(@jobs.show(params["jid"], api.client))
    end
  end

  # `POST /api/v1/jobs/:jid/retry` and `DELETE /api/v1/jobs/:jid`
  struct OneEndpoint
    include Azu::Endpoint(NoInput, Outcome)
    include Served

    def initialize(@jobs : Resources::Jobs, @retry : Bool)
    end

    def call : Outcome
      jid = params["jid"]
      Outcome.new(@retry ? @jobs.retry(jid, api) : @jobs.delete(jid, api))
    end
  end

  # What a bulk call names; the fields stay loose so the messages stay the ones the console has always shown.
  struct BulkRequest
    include Contract

    @[URI::Params::Field(ignore: true)]
    getter state : JSON::Any?
    @[URI::Params::Field(ignore: true)]
    getter queue : JSON::Any?
    @[URI::Params::Field(ignore: true)]
    getter jids : JSON::Any?

    def initialize(@state : JSON::Any? = nil, @queue : JSON::Any? = nil, @jids : JSON::Any? = nil)
    end
  end

  # `POST /api/v1/jobs/retry` and `POST /api/v1/jobs/delete`
  struct BulkEndpoint
    include Azu::Endpoint(BulkRequest, Outcome)
    include Served

    def initialize(@jobs : Resources::Jobs, @retry : Bool)
    end

    def call : Outcome
      body = bulk_request
      Outcome.new(@retry ? @jobs.retry_bulk(body.state, body.queue, body.jids, api) : @jobs.delete_bulk(body.state, body.queue, body.jids, api))
    end
  end
end
