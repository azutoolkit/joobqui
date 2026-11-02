module JoobQUI::Api::Endpoints::AuditTrail
  # A body the browser saves as a file instead of showing, written as `Api::Response.download` wrote it.
  struct Download
    include Azu::Response

    def initialize(@body : String, @content_type : String, @filename : String)
    end

    def render : String
      @body
    end

    def write_to(context : HTTP::Server::Context) : Nil
      context.response.status_code = 200
      context.response.headers["Content-Disposition"] = %(attachment; filename="#{@filename}")
      context.response.headers["X-Content-Type-Options"] = "nosniff"
      context.response.content_type = @content_type
      context.response.print(@body)
    end
  end

  alias Page = Json(Views::Page(AuditEvent))
  alias Answer = Page | Download

  # `GET /api/v1/audit`: a page of events, or with `format=csv|json` the selection as a file.
  struct ListEndpoint
    include Azu::Endpoint(NoInput, Answer)
    include Served

    get "/audit"
    require_role :admin
    summary "Search the audit log, or download the selection"
    description "With format=csv or json the answer is a file of at most #{Resources::AuditTrail::MAX_EXPORT} events, and the export is itself audited."

    def initialize(@trail : Resources::AuditTrail)
    end

    def call : Answer
      filter = @trail.filter(api)
      case format = api.text("format")
      when nil
        offset = Cursor.decode(api.text("cursor"))
        Page.new(@trail.page(filter, offset, api.int("limit", 50)))
      when "csv", "json"
        body, content_type, filename = @trail.export(api, filter, format)
        Download.new(body, content_type, filename)
      else
        raise Invalid.new("format must be csv or json")
      end
    end
  end
end
