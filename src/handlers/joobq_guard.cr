module JoobQUI::Handlers
  # Of JoobQ's own REST endpoints (`/joobq/*`) only the public health check is served. The rest bypassed what `/api/v1`
  # enforces (audit rows, the account's current standing, redaction of payloads and errors), and the console does not use
  # them, so they answer 404. Everything the console needs is under `/api/v1`.
  class JoobQGuard
    include HTTP::Handler

    HEALTH = "/joobq/health/"

    def call(context : HTTP::Server::Context) : Nil
      path = context.request.path
      return call_next(context) unless path == "/joobq" || path.starts_with?("/joobq/")
      return call_next(context) if path.starts_with?(HEALTH) && {"GET", "HEAD"}.includes?(context.request.method)

      context.response.status_code = 404
      context.response.content_type = "application/json"
      context.response.print({error: {code: "not_found", message: "No such route."}}.to_json)
    end
  end
end
