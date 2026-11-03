module JoobQUI::Api::Endpoints::Exports
  # A file the browser saves instead of showing, written as `Api::Response.download` wrote it.
  struct Download
    include Azu::Response

    def initialize(@export : Resources::Exports::Export)
    end

    def render : String
      @export.body
    end

    def write_to(context : HTTP::Server::Context) : Nil
      response = context.response
      response.status_code = 200
      response.headers["X-Export-Truncated"] = @export.truncated.to_s
      response.headers["Content-Disposition"] = %(attachment; filename="#{@export.filename}")
      response.headers["X-Content-Type-Options"] = "nosniff"
      response.content_type = @export.content_type
      response.print(@export.body)
    end
  end

  # `GET /api/v1/export/queues?format=csv|json`
  struct QueuesEndpoint
    include Azu::Endpoint(NoInput, Download)
    include Served

    get "/export/queues"
    summary "Download the queue list as CSV or JSON"
    description "Answers a file (text/csv by default)."

    def initialize(@exports : Resources::Exports)
    end

    def call : Download
      Download.new(@exports.queues(@exports.format(api.text("format"))))
    end
  end

  # `GET /api/v1/export/dlq?format=csv|json&queue=name&limit=n`
  struct DeadLettersEndpoint
    include Azu::Endpoint(NoInput, Download)
    include Served

    get "/export/dlq"
    summary "Download the dead letters as CSV or JSON"
    description "Answers a file (text/csv by default); X-Export-Truncated: true says there were more than the cap."

    def initialize(@exports : Resources::Exports)
    end

    def call : Download
      format = @exports.format(api.text("format"))
      queue = api.text("queue")
      @exports.known!(queue)
      Download.new(@exports.dead_letters(format, queue, api.int("limit", Resources::Exports::MAX_ROWS, Resources::Exports::MAX_ROWS)))
    end
  end
end
