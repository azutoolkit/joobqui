require "http"

module JoobQUI::Api::Pipeline
  # Routes the call, then checks that the caller may make it: the role the route needs, the second-factor enrolment
  # gate, and the CSRF header for cookie sessions. The order is part of the contract (404/405, role, enrolment, CSRF).
  class Authorize
    include HTTP::Handler

    def initialize(@router : Router)
    end

    def call(context : HTTP::Server::Context) : Nil
      call = context.api_call
      principal = call.principal
      method = context.request.method

      action, params, needed, call.pattern = @router.route(method, call.path)
      raise Forbidden.new("This needs the #{needed.wire} role.", "forbidden_role") if principal && !principal.role.at_least?(needed)
      if principal.try(&.enrolling) && !Handler::ENROLMENT.includes?("#{method} #{call.pattern}") && !Handler.public?(method, call.path)
        raise Forbidden.new("Set up two-factor authentication first: this account must have it before it can do anything else.", "mfa_enrolment_required")
      end

      guard_csrf(context, principal)
      call.action = action
      call.params = params
      call_next(context)
    end

    # Cookie sessions are sent by browsers on cross-site requests; a custom header is not, so requiring
    # it on every state-changing call (and on sign-in) closes that door. Bearer tokens are exempt.
    private def guard_csrf(context : HTTP::Server::Context, principal : Principal?) : Nil
      return if Handler::SAFE.includes?(context.request.method)
      return if principal && !principal.cookie
      return if context.request.headers[Handler::CSRF_HEADER]? == Handler::CSRF_VALUE

      raise Forbidden.new("Send the #{Handler::CSRF_HEADER}: #{Handler::CSRF_VALUE} header on state-changing requests.", "csrf")
    end
  end
end
