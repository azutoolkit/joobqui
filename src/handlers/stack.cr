module JoobQUI
  # The request pipeline, outermost first. The order matters:
  # - the static console goes before the session handlers, which rewrite the session cookies on every
  #   response (a slow asset response arriving after a sign-in would put the signed-out cookie back);
  # - the session is loaded before `Authentication` looks at it: each request has its own session, and
  #   `Authentication` asks it whether the user is signed in, so it must already be there.
  #
  # A product varies the stack in three places, named here so no entry point edits the array by position:
  # - *request_log* replaces the access log (the licensed products log without the query string);
  # - *outermost* sees every request before anything else, even before errors are rescued (the operations
  #   agent's credential gate);
  # - *before_console* sits after the security headers and before the console and the API (the license gate).
  def self.handler_stack(api : Api::Server, request_log : HTTP::Handler = Handler::Logger.new,
                         outermost : HTTP::Handler? = nil, before_console : HTTP::Handler? = nil) : Array(HTTP::Handler)
    stack = [] of HTTP::Handler
    outermost.try { |handler| stack << handler }
    stack << Handler::Rescuer.new << request_log << Handlers::SecurityHeaders.new
    before_console.try { |handler| stack << handler }
    stack << Api::StaticUi.new(ENV.fetch("JOOBQUI_UI_DIR", "public/ui"))
    stack << Handlers::SessionManager.new(session)
    stack << Handlers::Authentication.new(session: session, signin_path: "/ui/login", whitelist: SESSION_WHITELIST_REGEX)
    stack << api.metrics << api.handler << Handlers::JoobQGuard.new << Handlers::JoobQHealth.new
  end
end
