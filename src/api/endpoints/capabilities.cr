module JoobQUI::Api::Endpoints::Capabilities
  # The document, built whole before anything is written (as `Api::Json`).
  struct Page
    include Azu::Response

    def initialize(@document : Resources::Capabilities::Document)
    end

    # What the body is, for Azu's OpenAPI document.
    def self.openapi_type : Resources::Capabilities::Document.class
      Resources::Capabilities::Document
    end

    def render : String
      @document.to_json
    end

    def write_to(context : HTTP::Server::Context) : Nil
      text = render
      context.response.status_code = 200
      context.response.content_type = "application/json"
      context.response.print(text)
    end
  end

  # `GET /api/v1/capabilities`: public.
  struct ShowEndpoint
    include Azu::Endpoint(NoInput, Page)
    include Served

    get "/capabilities"
    public!
    summary "What this server can do and its limits"

    def initialize(@capabilities : Resources::Capabilities)
    end

    def call : Page
      Page.new(@capabilities.document)
    end
  end
end
