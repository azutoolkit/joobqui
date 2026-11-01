require "http"

module JoobQUI::Api::Pipeline
  # Counts the call once it has been answered: method, route pattern (not the path, which grows with ids), status and
  # duration. The live stream is one long connection, not a request: it would only skew the durations.
  class MetricsLabels
    include HTTP::Handler

    def initialize(@requests : Metrics::Requests)
    end

    def call(context : HTTP::Server::Context) : Nil
      started = Time.instant
      call_next(context)
      call = context.api_call
      @requests.observe(context.request.method, call.pattern, context.response.status_code, (Time.instant - started).total_seconds) unless call.stream?
    end
  end
end
