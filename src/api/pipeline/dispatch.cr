require "http"

module JoobQUI::Api::Pipeline
  # Runs the action of the route that matched, with the call's `Api::Request` (path parameters, caller, audit callback),
  # and writes its answer. The last handler of the chain.
  class Dispatch
    include HTTP::Handler

    def initialize(@audit : Audit)
    end

    def call(context : HTTP::Server::Context) : Nil
      call = context.api_call
      request = Request.new(context, call.params)
      call.principal.try { |principal| request.principal = principal }
      request.intent = @audit.intent_for(context, call)
      call.request = request
      (call.action || raise "no route matched").call(request).write_to(context)
    end
  end
end
