module JoobQUI::Handlers
  # Of JoobQ's own REST endpoints (`/joobq/*`) only the public health check is served. The rest bypassed what `/api/v1`
  # enforces (audit rows, the account's current standing, redaction of payloads and errors), and the console does not use
  # them, so they answer 404. Everything the console needs is under `/api/v1`.
  class JoobQGuard
    include HTTP::Handler

    HEALTH = "/joobq/health/check"

    def call(context : HTTP::Server::Context) : Nil
      path = context.request.path
      return call_next(context) unless path == "/joobq" || path.starts_with?("/joobq/")
      return call_next(context) if path == HEALTH && {"GET", "HEAD"}.includes?(context.request.method)

      context.response.status_code = 404
      context.response.content_type = "application/json"
      context.response.print({error: {code: "not_found", message: "No such route."}}.to_json)
    end
  end

  # Serve only the public legacy health contract, without installing JoobQ's
  # authenticated management router or requiring unused management API tokens.
  class JoobQHealth
    include HTTP::Handler

    def call(context : HTTP::Server::Context) : Nil
      return call_next(context) unless context.request.path == JoobQGuard::HEALTH && {"GET", "HEAD"}.includes?(context.request.method)
      healthy = JoobQ::RedisStore.instance.redis.ping == "PONG"
      context.response.status_code = healthy ? 200 : 503
      context.response.content_type = "application/json"
      context.response << {status: healthy ? "healthy" : "unhealthy"}.to_json unless context.request.method == "HEAD"
    rescue ::Redis::Error | IO::Error
      context.response.status_code = 503
      context.response.content_type = "application/json"
      context.response << %({"status":"unhealthy"}) unless context.request.method == "HEAD"
    end
  end
end
