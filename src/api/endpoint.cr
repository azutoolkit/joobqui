module JoobQUI::Api
  # A request with nothing to read from the caller (a plain GET): an Azu contract without fields, so Azu parses nothing.
  struct NoInput
    include Azu::Request
  end
end

module JoobQUI::Api
  # A JSON answer built whole before anything is written: if the value cannot be serialised the caller gets the error
  # envelope, not half a document (`Azu::Response::Json` streams). Use it for `200` and `201` bodies.
  struct Json(T)
    include Azu::Response

    def initialize(@value : T, @status : Int32 = 200)
    end

    # What the body is, for Azu's OpenAPI document: the wrapped value's own schema.
    def self.openapi_type : T.class
      T
    end

    def render : String
      @value.to_json
    end

    def write_to(context : HTTP::Server::Context) : Nil
      text = render
      context.response.status_code = @status
      context.response.content_type = "application/json"
      context.response.print(text)
    end
  end
end
