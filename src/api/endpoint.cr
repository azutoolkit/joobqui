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
      endpoint.call(req.context)
      Response.written
    end
  end
end
