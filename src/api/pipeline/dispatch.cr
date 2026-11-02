require "http"

module JoobQUI::Api::Pipeline
  # Runs the action of the route that matched, with the call's `Api::Request` (path parameters, caller, audit callback),
  # and writes its answer. Azu's router calls it, through the route's `RouteTarget`, once authentication, the role, the
  # second-factor gate and the CSRF header have passed.
  class Dispatch
    def initialize(@audit : Audit)
    end

    def run(context : HTTP::Server::Context, action : Action) : Nil
      call = context.api_call
      request = Request.new(context, context.request.path_params)
      call.principal.try { |principal| request.principal = principal }
      request.intent = @audit.intent_for(context, call)
      call.request = request
      action.call(request).write_to(context)
    end
  end
end
