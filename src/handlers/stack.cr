module JoobQUI
  # The request pipeline, outermost first. The order matters:
  # - the static console goes before the session handlers, which rewrite the session cookies on every
  #   response (a slow asset response arriving after a sign-in would put the signed-out cookie back);
  # - the session is loaded before `Authentication` looks at it: each request has its own session, and
  #   `Authentication` asks it whether the user is signed in, so it must already be there.
  #
  # An entry point varies the stack in four places, named here so none edits the array by position:
  # - *request_log* replaces the access log (the server logs without the query string: `Handlers::SafeRequestLog`);
  # - *outermost* sees every request before anything else, even before errors are rescued;
  # - *probes* answers `/healthz` and `/readyz` right after the security headers, before *before_console*;
  # - *before_console* sits after the security headers and before the console and the API (the server puts
  #   `Handlers::SdkGate` there: the SDK gateway's token check).
  def self.handler_stack(api : Api::Server, request_log : HTTP::Handler = Handler::Logger.new,
                         outermost : HTTP::Handler? = nil, before_console : HTTP::Handler? = nil,
                         probes : HTTP::Handler? = nil) : Array(HTTP::Handler)
    stack = [] of HTTP::Handler
    outermost.try { |handler| stack << handler }
    stack << Handler::Rescuer.new << request_log << security_headers
    probes.try { |handler| stack << handler }
    before_console.try { |handler| stack << handler }
    stack << Api::StaticUi.new(default_ui_dir)
    stack << Handlers::SessionManager.new(session)
    stack << Handlers::Authentication.new(session: session, signin_path: "/ui/login", whitelist: SESSION_WHITELIST_REGEX)
    stack << api.metrics << api.handler << Handlers::JoobQGuard.new << Handlers::JoobQHealth.new
  end

  def self.default_ui_dir : String
    if configured = ENV["JOOBQUI_UI_DIR"]?.try(&.strip.presence)
      configured
    elsif File.file?("public/ui/index.html")
      "public/ui"
    elsif File.file?("frontend/.output/public/index.html")
      "frontend/.output/public"
    else
      "public/ui"
    end
  end

  # `script-src` is completed with the hashes of the served build's inline scripts (ScriptPolicy): no
  # 'unsafe-inline' and no 'unsafe-eval'.
  CONTENT_SECURITY_POLICY = [
    "default-src 'self'",
    "script-src 'self'",
    "style-src 'self' 'unsafe-inline'",
    "img-src 'self' data:",
    "font-src 'self'",
    "connect-src 'self' ws: wss:",
    "frame-ancestors 'self'",
  ]

  def self.content_security_policy(ui_dir : String = default_ui_dir) : String
    ScriptPolicy.apply(CONTENT_SECURITY_POLICY, ui_dir)
  end

  # Azu's handler with this console's policy. HSTS is sent in production only, as before; the two cross-origin
  # policies Azu adds by default are left off so the response headers keep their contract. No referrer is sent
  # anywhere: a console address can name a queue, a job or a workflow.
  def self.security_headers : Azu::Handler::SecurityHeaders
    Azu::Handler::SecurityHeaders.new(
      referrer_policy: "no-referrer",
      content_security_policy: content_security_policy,
      hsts: ENV["CRYSTAL_ENV"]? == "production",
      cross_origin_opener_policy: nil,
      cross_origin_resource_policy: nil)
  end
end
