module JoobQUI::Api
  # A request with nothing to read from the caller (a plain GET): an Azu contract without fields, so Azu parses nothing.
  struct NoInput
    include Azu::Request
  end

  # Runs an Azu endpoint for a call to `/api/v1`. By the time an action runs, `Api::Handler` has authenticated the caller
  # and checked the role and the CSRF header; it also turns an `Api::Error` raised here into the error envelope and
  # writes the audit row. The endpoint writes its own answer on the same context, so nothing is left for the handler to
  # write (`Response.written`).
  #
  # This is the seam while the platform concerns move out of the handler into Azu handlers (plan phase P2): a resource
  # migrates by registering its route as before and serving it with an endpoint.
  module Endpoint
    def self.serve(endpoint : Azu::Routable, req : Request) : Response
      req.context.request.path_params = req.params
      req.context.joobqui_api_request = req
      endpoint.call(req.context)
      Response.written(req.context.response.status_code) # the status is what was written, for a caller that calls the action directly
    end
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
