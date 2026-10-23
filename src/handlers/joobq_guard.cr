module JoobQUI::Handlers
  # JoobQ's own REST endpoints (`/joobq/*`) only check that someone is signed in. Reading is open to every role;
  # changing anything needs an operator and the console's CSRF header, as in `/api/v1`.
  class JoobQGuard
    include HTTP::Handler

    SAFE = %w[GET HEAD OPTIONS]

    def call(context : HTTP::Server::Context) : Nil
      return call_next(context) unless guarded?(context.request)

      role = Api::Role.from_wire?(JoobQUI.session.current_session.role)
      return refuse(context, "forbidden_role", "This needs the operator role.") unless role && role.at_least?(Api::Role::Operator)
      return refuse(context, "csrf", "Send the #{Api::Handler::CSRF_HEADER}: #{Api::Handler::CSRF_VALUE} header on state-changing requests.") unless context.request.headers[Api::Handler::CSRF_HEADER]? == Api::Handler::CSRF_VALUE

      call_next(context)
    end

    private def guarded?(request : HTTP::Request) : Bool
      request.path.starts_with?("/joobq/") && !SAFE.includes?(request.method)
    end

    private def refuse(context : HTTP::Server::Context, code : String, message : String) : Nil
      context.response.status_code = 403
      context.response.content_type = "application/json"
      context.response.print({error: {code: code, message: message}}.to_json)
    end
  end
end
