require "http"

module JoobQUI::Api::Pipeline
  # Turns what the rest of the chain raises into the error envelope, so no inner handler writes one: an `Api::Error` is
  # itself, a Redis failure is a 503, anything else a 500 that is logged with the request id and says nothing else.
  class ApiErrors
    include HTTP::Handler

    def call(context : HTTP::Server::Context) : Nil
      call_next(context)
    rescue ex : Error
      call = context.api_call
      call.pattern = ex.pattern || call.pattern if ex.is_a?(MethodNotAllowed)
      ex.write_envelope(context, call.request_id)
    rescue ex : ::Redis::Error
      Handler::Log.error(exception: ex) { "Redis failed in #{context.request.method} #{Api.clean(context.request.path, 200)}" }
      Unavailable.new("The data store is not answering; try again.").write_envelope(context, context.api_call.request_id)
    rescue ex
      Handler::Log.error(exception: ex) { "Unhandled error in #{context.request.method} #{Api.clean(context.request.path, 200)}" }
      Error.new(500, "internal_error", "Something went wrong.").write_envelope(context, context.api_call.request_id)
    end
  end
end
