require "http"

module JoobQUI::Api::Pipeline
  # Starts the call: its state, and an answer that is never cached. The request id is already on the response
  # (`Azu::Handler::RequestId`, first in the chain: the client's if short and plain, otherwise a fresh one).
  class RequestContext
    include HTTP::Handler

    def call(context : HTTP::Server::Context) : Nil
      context.response.headers["Cache-Control"] = "no-store"
      context.joobqui_call = Call.new(context.response.headers["X-Request-ID"], context.request.path[Handler::PREFIX.size..])
      call_next(context)
    end
  end
end
