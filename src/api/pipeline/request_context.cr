require "http"

module JoobQUI::Api::Pipeline
  # Starts the call: its state, and an answer that is never cached. The request id is already on the response
  # (`Azu::Handler::RequestId`, first in the chain: the client's if short and plain, otherwise a fresh one).
  class RequestContext
    include HTTP::Handler

    def call(context : HTTP::Server::Context) : Nil
      context.response.headers["Cache-Control"] = "no-store"
      squeeze_path(context.request)
      call = Call.new(context.response.headers["X-Request-ID"], context.request.path[Handler::PREFIX.size..])
      context.joobqui_call = call
      # The live feed is one long connection, not a request: metrics and the audit log leave it out.
      call.stream = true if call.path == "/stream" && context.request.method == "GET"
      call_next(context)
    end

    # `//capabilities` is `/capabilities`: empty segments are dropped before anything looks at the path, so routing, the
    # public-route check and the role check all see the same one.
    private def squeeze_path(request : HTTP::Request) : Nil
      path = request.path
      request.path = "/#{path.split('/', remove_empty: true).join('/')}" if path.includes?("//")
    end
  end
end
