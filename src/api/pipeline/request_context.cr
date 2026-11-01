require "http"
require "uuid"

module JoobQUI::Api::Pipeline
  # Gives the call its request id (the caller's, if it is short and plain; anything else could carry control characters
  # into the log) and its `Call`, and marks the answer as not cacheable.
  class RequestContext
    include HTTP::Handler

    def call(context : HTTP::Server::Context) : Nil
      offered = context.request.headers["X-Request-Id"]?
      request_id = offered && Handler::REQUEST_ID.matches?(offered) ? offered : UUID.random.to_s
      context.response.headers["X-Request-Id"] = request_id
      context.response.headers["Cache-Control"] = "no-store"
      context.joobqui_call = Call.new(request_id, context.request.path[Handler::PREFIX.size..])
      call_next(context)
    end
  end
end
