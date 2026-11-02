require "http"

module JoobQUI::Api::Pipeline
  # Starts the call: its state, and an answer that is never cached. The request id is already on the response
  # (`Azu::Handler::RequestId`, first in the chain: the client's if short and plain, otherwise a fresh one).
  class RequestContext
    include HTTP::Handler

    def call(context : HTTP::Server::Context) : Nil
      context.response.headers["Cache-Control"] = "no-store"
      call = Call.new(context.response.headers["X-Request-ID"], context.request.path[Handler::PREFIX.size..])
      context.joobqui_call = call
      # The live feed is one long connection, not a request: metrics and the audit log leave it out.
      call.stream = true if call.path == "/stream" && context.request.method == "GET"
      call_next(context)
    end
  end
end
