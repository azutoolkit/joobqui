require "http"

module JoobQUI::Api::Pipeline
  # Renders what the rest of the chain raises: an Azu error as the envelope Azu writes for it, a Redis failure as a 503,
  # anything else as a 500 that is logged with the request id and says nothing else.
  class ApiErrors
    include HTTP::Handler

    def call(context : HTTP::Server::Context) : Nil
      call_next(context)
    rescue ex : Error
      call = context.api_call
      call.pattern = ex.pattern || call.pattern if ex.is_a?(MethodNotAllowed)
      ex.to_s(context)
    rescue ex : ::Redis::Error
      Handler::Log.error(exception: ex) { "Redis failed in #{context.request.method} #{Api.clean(context.request.path, 200)}" }
      Unavailable.new("The data store is not answering; try again.").to_s(context)
    rescue ex
      Handler::Log.error(exception: ex) { "Unhandled error in #{context.request.method} #{Api.clean(context.request.path, 200)}" }
      Api.error(500, "internal_error", "Something went wrong.").to_s(context)
    end
  end
end
