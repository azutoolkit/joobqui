module JoobQUI
  # The request pipeline, outermost first. The order matters:
  # - the static console goes before the session handlers, which rewrite the session cookies on every
  #   response (a slow asset response arriving after a sign-in would put the signed-out cookie back);
  # - the session is loaded before `Authentication` looks at it: each request has its own session, and
  #   `Authentication` asks it whether the user is signed in, so it must already be there.
  def self.handler_stack(api : Api::Server) : Array(HTTP::Handler)
    [
      Handler::Rescuer.new,
      Handler::Logger.new,
      Handlers::SecurityHeaders.new,
      Api::StaticUi.new(ENV.fetch("JOOBQUI_UI_DIR", "public/ui")),
      Handlers::StripeWebhook.new,
      Handlers::SessionManager.new(session),
      Handlers::Authentication.new(session: session, signin_path: "/sessions/new", whitelist: SESSION_WHITELIST_REGEX),
      api.handler,
      JoobQ::APIHandler.new,
    ] of HTTP::Handler
  end
end
