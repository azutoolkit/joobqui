module JoobQUI::Api::Endpoints::ApiDescription
  # An answer that is already JSON text (the OpenAPI document is built once and kept).
  struct Document
    include Azu::Response

    def initialize(@text : String)
    end

    def render : String
      @text
    end

    def write_to(context : HTTP::Server::Context) : Nil
      context.response.status_code = 200
      context.response.content_type = "application/json"
      context.response.print(@text)
    end
  end

  # `GET /api/v1/openapi.json`: public.
  struct ShowEndpoint
    include Azu::Endpoint(NoInput, Document)
    include Served

    get "/openapi.json"
    public!
    summary "The OpenAPI 3.1 description of this API"
    description "Generated from the server's route table, so it lists exactly the routes that exist, with the role each one needs (x-required-role)."

    def initialize(@description : Resources::ApiDescription)
    end

    def call : Document
      Document.new(@description.body)
    end
  end
end
