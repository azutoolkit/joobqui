require "http/server"
require "openssl"
require "json"
require "log"
require "sync/mutex"
require "uri"
require "../bootstrap"
require "./setup_code"
require "./connection_check"
require "../../handlers/static_ui_handler"

module JoobQUI::Bootstrap
  # How the wizard connects the server to the admin's JoobQ organization ("Sign in with JoobQ"): `start` gives the
  # portal address to send the browser to, `finish` turns the one-time code the portal sent back into the licence key.
  # The real one is `JoobQConnect`; specs use a fake.
  abstract class Connector
    record Started, url : String, state : String, verifier : String do
      def inspect(io : IO) : Nil
        io << "Connector::Started([redacted])"
      end
    end

    record Connected, license_key : String, organization_id : String, tier : String, origin : String do
      def inspect(io : IO) : Nil
        io << "Connector::Connected(" << organization_id << ", " << tier << ", " << origin << ", [redacted])"
      end
    end

    # A refusal with a code the wizard shows (never a secret).
    class Refused < Exception
      getter code : String

      def initialize(@code : String, message : String)
        super(message)
      end
    end

    abstract def start(origin : String, name : String) : Started
    abstract def finish(code : String, verifier : String, origin : String) : Connected

    # What a licence saved earlier says (organization, tier, address), for the wizard to show; nil when unreadable.
    abstract def describe(license_key : String) : Connected?
  end

  # The server a self-hosted web process runs while it has no configuration: no Redis, no PostgreSQL, no Azu stack.
  # It serves the console (whose /setup page is the wizard), the health check (as `setup_required`) and
  # `/api/v1/setup*`; every other API call answers 503 `setup_required` and every other path redirects to the wizard.
  # Finishing saves the bootstrap file and restarts the process into the real server (`Process.exec`).
  class SetupServer
    Log = ::Log.for("joobqui.setup")

    PREFIX = "/api/v1/setup"
    # The names the wizard writes; a name the operator already set in the environment is shown locked and not saved.
    WIZARD_NAMES = %w[JOOBQUI_PUBLIC_URL DATABASE_URL] + ConnectionCheck::REDIS_NAMES

    # The console's policy (the Nuxt build needs inline scripts), without framing.
    CONSOLE_POLICY = "default-src 'self'; script-src 'self' 'unsafe-inline' 'unsafe-eval'; style-src 'self' 'unsafe-inline'; img-src 'self' data:; font-src 'self' data:; connect-src 'self'; frame-ancestors 'none'"

    getter code : SetupCode

    def initialize(@store : Store, @env : Hash(String, String) | ENV.class = ENV, @code : SetupCode = SetupCode.new,
                   @restart : Proc(Nil) = -> { SetupServer.restart }, ui_dir : String = SetupServer.ui_dir,
                   @dev_origins : Bool = {{ flag?(:dev_bypass) }}, @connector : Connector? = nil,
                   @license_required : Bool = false)
      @ui_dir = ui_dir
      @ui = Api::StaticUi.new(ui_dir)
      @lock = Sync::Mutex.new
      @completed = false
      @pending = {} of String => {String, String, Time::Instant, String} # state => {verifier, origin, started, browser nonce}
      @connected = nil.as(Connector::Connected?)
      @tls = false
      # A licence saved by an earlier run of the wizard (the browser came back, then the wizard was left or the server
      # restarted) counts: the admin does not have to sign in again.
      if (key = (@store.load rescue nil).try(&.license)) && (connector = @connector)
        @connected = connector.describe(key)
      end
    end

    private def connected : Connector::Connected?
      @lock.synchronize { @connected }
    end

    CONNECT_TTL = 10.minutes
    # Ties a connect callback to the browser that started it (the setup cookie is SameSite=Strict, so it is not sent on
    # the portal's cross-site return; this one is Lax, which a top-level navigation back does carry).
    CONNECT_COOKIE      = "joobqui.setup_connect"
    CONNECT_COOKIE_PATH = "/api/v1/license/connect"

    # Prints the code and serves until the wizard finishes (the process is then replaced) or it is stopped.
    def run(host : String = @env["HOST"]? || "0.0.0.0", port : Int32 = (@env["PORT"]? || "4000").to_i) : Nil
      server = HTTP::Server.new([self.handler])
      cert, key = @env["SSL_CERT"]?.try(&.strip.presence), @env["SSL_KEY"]?.try(&.strip.presence)
      if cert && key
        # The same certificate the server uses once set up (Azu reads SSL_CERT and SSL_KEY too).
        context = OpenSSL::SSL::Context::Server.new
        begin
          context.certificate_chain = cert
          context.private_key = key
        rescue ex : OpenSSL::Error
          abort "ERROR: SSL_CERT or SSL_KEY cannot be used (#{ex.class.name}); fix them or unset both."
        end
        server.bind_tls(host, port, context)
        @tls = true
      else
        server.bind_tcp(host, port)
      end
      announce(host, port)
      server.listen
    end

    def announce(host : String, port : Int32, io : IO = STDOUT) : Nil
      line = "=" * 64
      io.puts line
      io.puts "  JoobQ is not set up yet. Open #{@tls ? "https" : "http"}://#{host == "0.0.0.0" ? "<this host>" : host}:#{port}/ in a browser"
      io.puts "  and enter this setup code:"
      io.puts
      io.puts "      #{@code.code}"
      io.puts
      io.puts "  The code changes every time the server starts until setup is finished."
      io.puts "  Settings are saved in #{@store.path}."
      unless @tls
        io.puts "  This page is plain HTTP: put a TLS proxy in front (or set SSL_CERT and SSL_KEY), or open it"
        io.puts "  only from a trusted network, since the code and the database passwords cross the network."
      end
      unless persistent?
        io.puts "  WARNING: #{@store.dir} is not a mounted volume. Mount one there, or the settings (and the"
        io.puts "  secrets the server generates) are lost when the container is recreated."
      end
      unless File.file?(File.join(@ui_dir, "index.html"))
        io.puts "  WARNING: the console was not found in #{@ui_dir} (set JOOBQUI_UI_DIR): the setup page cannot be shown."
      end
      io.puts line
      io.flush
    end

    # Where the built console is, looked for as the server does (`JoobQUI.default_ui_dir`).
    def self.ui_dir(env = ENV) : String
      if configured = env["JOOBQUI_UI_DIR"]?.try(&.strip.presence)
        configured
      elsif !File.file?("public/ui/index.html") && File.file?("frontend/.output/public/index.html")
        "frontend/.output/public"
      else
        "public/ui"
      end
    end

    def handler : HTTP::Handler
      Handler.new(self)
    end

    class Handler
      include HTTP::Handler

      def initialize(@server : SetupServer)
      end

      def call(context : HTTP::Server::Context) : Nil
        @server.call(context)
      end
    end

    def call(context : HTTP::Server::Context) : Nil
      request = context.request
      response = context.response
      response.headers["Cache-Control"] = "no-store"
      response.headers["X-Content-Type-Options"] = "nosniff"
      response.headers["X-Frame-Options"] = "DENY"
      path = request.path

      if path == "/joobq/health/check" && {"GET", "HEAD"}.includes?(request.method)
        return json(response, 200, {status: "setup_required"})
      end
      if path == PREFIX || path.starts_with?("#{PREFIX}/")
        return api(context, path[PREFIX.size..])
      end
      if path == "/api/v1/license/connect/callback" && request.method == "GET"
        return connect_callback(context)
      end
      if path.starts_with?("/api/")
        return error(response, 503, "setup_required", "This server is not set up yet: open it in a browser and follow the setup.")
      end
      if path == "/ui" || path.starts_with?("/ui/")
        context.response.headers["Content-Security-Policy"] = CONSOLE_POLICY
        return @ui.call(context)
      end
      response.status_code = 302
      response.headers["Location"] = "/ui/setup"
    end

    private def api(context : HTTP::Server::Context, rest : String) : Nil
      request = context.request
      response = context.response
      verified = @code.valid_session?(request.cookies[SetupCode::COOKIE]?.try(&.value))

      if request.method == "GET" && rest.empty?
        return json(response, 200, status(verified))
      end
      if request.method == "GET" && rest == "/connect"
        return connect_start(context, verified)
      end
      return error(response, 405, "method_not_allowed", "Use POST.") unless request.method == "POST"
      return error(response, 403, "csrf_header_missing", "Send the X-Requested-With: joobqui header.") unless request.headers["X-Requested-With"]? == "joobqui"
      body = read_json(request) || return error(response, 422, "invalid_json", "The body must be a JSON object.")

      case rest
      when "/code"
        case @code.check(body["code"]?.try(&.as_s?) || "")
        when :ok
          cookie = HTTP::Cookie.new(SetupCode::COOKIE, @code.session_token, path: "/", http_only: true,
            secure: secure?(request), samesite: HTTP::Cookie::SameSite::Strict, max_age: SetupCode::SESSION_TTL)
          response.cookies << cookie
          json(response, 200, status(true))
        when :throttled
          error(response, 429, "too_many_attempts", "Too many tries. Wait a minute, then enter the code from the server's log.")
        else
          error(response, 422, "invalid_setup_code", "That is not the setup code. It is printed in the server's log, and changes on every restart.")
        end
      when "/test"
        return error(response, 401, "setup_code_required", "Enter the setup code first.") unless verified
        values = connection_values(body)
        json(response, 200, {redis: ConnectionCheck.redis(values), database: postgres_check(values)})
      when "/complete"
        return error(response, 401, "setup_code_required", "Enter the setup code first.") unless verified
        complete(response, body)
      else
        error(response, 404, "not_found", "No such setup step.")
      end
    end

    # One save at a time: two browsers (or a double click) must not each write a file and a key.
    private def complete(response : HTTP::Server::Response, body : JSON::Any) : Nil
      @lock.synchronize { complete_once(response, body) }
    end

    private def complete_once(response : HTTP::Server::Response, body : JSON::Any) : Nil
      existing = begin
        @store.load
      rescue Invalid
        nil
      end
      if @completed || (existing && !Bootstrap.setup_required?(existing, [] of String, @env, @license_required))
        # Already saved (a repeated call, or another replica on the same volume): restart into it.
        json(response, 202, {restarting: true})
        schedule_restart(response) unless @completed
        @completed = true
        return
      end
      connected = @connected # under @lock (complete holds it)
      if @license_required && connected.nil?
        return error(response, 422, "connect_required", "Sign in with JoobQ first: the server needs your organization's licence.")
      end
      problems = {} of String => String
      public_url = connected ? connected.origin : public_url(body["public_url"]?.try(&.as_s?), problems)
      values = connection_values(body)
      redis = ConnectionCheck.redis(values)
      database = postgres_check(values)
      problems["redis"] = redis.message unless redis.ok
      problems["database_url"] = database.message unless database.ok
      unless problems.empty?
        return json(response, 422, {error: {code: "setup_invalid", message: "Some settings need attention.", details: problems}})
      end
      unless @store.writable?
        return error(response, 422, "data_dir_not_writable", "#{@store.dir} is not writable: mount a volume there, or set #{Store::DIR_ENV} to a writable directory.")
      end

      # A reconnect keeps what was saved before (the environment of this process holds it too, so it is not "set by
      # the environment" here).
      saved = existing.try(&.values.dup) || {} of String => String
      unless Bootstrap.set?(@env, "JOOBQUI_PUBLIC_URL") && !saved.has_key?("JOOBQUI_PUBLIC_URL")
        saved["JOOBQUI_PUBLIC_URL"] = public_url.not_nil!
      end
      values.each { |name, value| saved[name] = value unless Bootstrap.set?(@env, name) && !saved.has_key?(name) }
      Bootstrap.secrets_to_generate(@env).each { |name, value| saved[name] ||= value }
      begin
        @store.save(saved, connected.try(&.license_key) || existing.try(&.license))
      rescue ex : Invalid
        return error(response, 422, "data_dir_not_writable", ex.message.to_s)
      end
      @completed = true
      Log.info { "Setup saved to #{@store.path}; restarting into the server." }
      json(response, 202, {restarting: true})
      schedule_restart(response)
    end

    # Answers first, then replaces the process. When that fails the process exits, so its supervisor starts it again
    # and the new start finds the saved settings.
    private def schedule_restart(response : HTTP::Server::Response) : Nil
      response.close
      spawn do
        sleep 300.milliseconds
        begin
          @restart.call
        rescue ex
          Log.error { "Could not restart into the server (#{ex.class.name}); exiting so it is started again." }
          exit 1
        end
      end
    end

    # The connection settings as environment names: what the wizard sent, with what the environment already sets
    # winning (it would win at start anyway).
    def connection_values(body : JSON::Any) : Hash(String, String)
      values = {} of String => String
      redis = body["redis"]?
      if redis && redis.as_h?
        if url = text(redis["url"]?)
          values["REDIS_URL"] = url
        else
          text(redis["host"]?).try { |host| values["REDIS_HOST"] = host }
          redis["port"]?.try { |port| (port.as_i? || port.as_s?.try(&.to_i?)).try { |p| values["REDIS_PORT"] = p.to_s } }
          text(redis["user"]?).try { |user| values["REDIS_USER"] = user }
          redis["password"]?.try(&.as_s?).presence.try { |password| values["REDIS_PASS"] = password }
          values["REDIS_TLS"] = "true" if redis["tls"]?.try(&.as_bool?)
        end
        values["REDIS_TLS_VERIFY"] = "false" if redis["tls_verify"]?.try(&.as_bool?) == false
      end
      text(body["database_url"]?).try { |url| values["DATABASE_URL"] = url }
      merged = {} of String => String
      (ConnectionCheck::REDIS_NAMES + ["DATABASE_URL"]).each do |name|
        if Bootstrap.set?(@env, name)
          merged[name] = @env[name]
        elsif value = values[name]?
          merged[name] = value
        end
      end
      merged
    end

    private def postgres_check(values : Hash(String, String)) : ConnectionCheck::Result
      url = values["DATABASE_URL"]? || return ConnectionCheck::Result.new(false, "Enter the PostgreSQL URL.")
      ConnectionCheck.postgres(url)
    end

    # An https origin (http only for localhost in development builds), without a path.
    private def public_url(raw : String?, problems : Hash(String, String)) : String?
      raw = @env["JOOBQUI_PUBLIC_URL"] if Bootstrap.set?(@env, "JOOBQUI_PUBLIC_URL")
      uri = raw.try(&.strip.presence).try { |text| URI.parse(text) rescue nil }
      host = uri.try(&.host).presence
      local = host.in?("localhost", "127.0.0.1", "::1", "[::1]")
      unless uri && host && (uri.scheme == "https" || (@dev_origins && local && uri.scheme == "http"))
        problems["public_url"] = "Enter the https address people will open the console at, such as https://jobs.example.com."
        return nil
      end
      unless uri.path.in?("", "/") && uri.query.nil? && uri.user.nil?
        problems["public_url"] = "Enter only the scheme and host (and port), without a path."
        return nil
      end
      host = "[#{host}]" if host.includes?(':') && !host.starts_with?('[')
      "#{uri.scheme}://#{host}#{uri.port ? ":#{uri.port}" : ""}"
    end

    # Sends the browser to the portal to sign in and pick the organization. The public address it names is where the
    # portal sends the browser back, and the address the licence is issued for.
    private def connect_start(context : HTTP::Server::Context, verified : Bool) : Nil
      response = context.response
      return error(response, 401, "setup_code_required", "Enter the setup code first.") unless verified
      connector = @connector || return error(response, 404, "connect_unavailable", "This build does not connect to JoobQ.")
      problems = {} of String => String
      origin = public_url(context.request.query_params["public_url"]?, problems) || return error(response, 422, "invalid_public_url", problems["public_url"])
      started = connector.start(origin, @env["JOOBQUI_DEPLOYMENT_NAME"]? || "")
      nonce = Random::Secure.urlsafe_base64(32, padding: false)
      @lock.synchronize do
        now = Time.instant
        @pending.reject! { |_, entry| now - entry[2] > CONNECT_TTL }
        @pending.delete(@pending.first_key) if @pending.size >= 16
        @pending[started.state] = {started.verifier, origin, now, nonce}
      end
      response.cookies << HTTP::Cookie.new(CONNECT_COOKIE, nonce, path: CONNECT_COOKIE_PATH, http_only: true,
        secure: secure?(context.request), samesite: HTTP::Cookie::SameSite::Lax, max_age: CONNECT_TTL)
      response.status_code = 303
      response.headers["Location"] = started.url
    end

    # The portal sent the browser back with a one-time code. The setup cookie is not sent on this cross-site return
    # (it is SameSite=Strict); the proof is the state (made for this process within the last ten minutes, usable once)
    # together with the connect cookie set on the browser that started it. A state copied into another browser (one
    # signed in to another organization) is refused, and does not spend the admin's own attempt.
    private def connect_callback(context : HTTP::Server::Context) : Nil
      params = context.request.query_params
      state = params["state"]?.to_s
      nonce = context.request.cookies[CONNECT_COOKIE]?.try(&.value).to_s
      pending = if state.bytesize.in?(32..128)
                  @lock.synchronize do
                    entry = @pending[state]?
                    @pending.delete(state) if entry && Crypto::Subtle.constant_time_compare(entry[3], nonce)
                  end
                end
      context.response.cookies << HTTP::Cookie.new(CONNECT_COOKIE, "", path: CONNECT_COOKIE_PATH, http_only: true,
        secure: secure?(context.request), samesite: HTTP::Cookie::SameSite::Lax, max_age: Time::Span.zero) if pending
      outcome =
        if pending.nil? || Time.instant - pending[2] > CONNECT_TTL
          "invalid_login_state"
        elsif (connector = @connector).nil?
          "connect_unavailable"
        else
          begin
            result = connector.finish(params["code"]?.to_s, pending[0], pending[1])
            keep_license(result)
            Log.info { "Connected to JoobQ (organization #{result.organization_id})." }
            nil
          rescue ex : Invalid
            Log.error { "Connected to JoobQ, but the licence could not be saved: #{ex.message}" }
            "data_dir_not_writable"
          rescue ex : Connector::Refused
            Log.warn { "Connecting to JoobQ failed: #{ex.code}" }
            ex.code
          end
        end
      context.response.status_code = 303
      context.response.headers["Location"] = outcome ? "/ui/setup?#{URI::Params{"connect_error" => outcome}}" : "/ui/setup"
    end

    # Saves the licence at once (with whatever was saved before), so a wizard left half-way keeps it: the portal has
    # already registered the deployment, and its secret exists nowhere else.
    private def keep_license(result : Connector::Connected) : Nil
      @lock.synchronize do
        existing = @store.load rescue nil
        @store.save(existing.try(&.values) || {} of String => String, result.license_key)
        @connected = result
      end
    end

    def status(verified : Bool) : NamedTuple
      locked = WIZARD_NAMES.select { |name| Bootstrap.set?(@env, name) }
      {
        setup_required:      true,
        code_verified:       verified,
        data_dir:            verified ? @store.dir : "",
        data_dir_writable:   @store.writable?,
        data_dir_persistent: persistent?,
        locked:              verified ? locked : [] of String,
        license_required:    @license_required,
        connect_available:   !@connector.nil?,
        connected:           verified ? connected.try { |c| {organization_id: c.organization_id, tier: c.tier, origin: c.origin} } : nil,
      }
    end

    # False in a container whose data directory is not on a lasting mount of its own: in the container's writable
    # layer, on a tmpfs, or on an anonymous volume (what `VOLUME /data` gives a container started without `-v`, and a
    # recreated container gets a new one). Outside a container, or when it cannot tell, true.
    def persistent?(mountinfo : String = "/proc/self/mountinfo", container : Bool = SetupServer.container?) : Bool
      return true unless container && File.exists?(mountinfo)
      dir = File.expand_path(@store.dir)
      covering = File.read_lines(mountinfo).compact_map do |line|
        fields = line.split(' ')
        point = fields[4]? || next
        next unless point != "/" && (dir == point || dir.starts_with?("#{point}/"))
        fstype = (dash = fields.index("-")) ? fields[dash + 1]? : nil
        {point, fields[3]? || "", fstype || ""}
      end
      mount = covering.max_by? { |point, _, _| point.size } || return false
      _, root, fstype = mount
      fstype != "tmpfs" && !ANONYMOUS_VOLUME.matches?(root)
    rescue IO::Error
      true
    end

    ANONYMOUS_VOLUME = %r{/volumes/[0-9a-f]{64}/_data\z}

    def self.container? : Bool
      File.exists?("/.dockerenv") || File.exists?("/run/.containerenv") || !ENV["container"]?.nil?
    end

    private def secure?(request : HTTP::Request) : Bool
      @tls || request.headers["X-Forwarded-Proto"]?.try(&.downcase) == "https"
    end

    private def read_json(request : HTTP::Request) : JSON::Any?
      body = request.body.try { |io| String.build { |text| IO.copy(io, text, 64 * 1024) } } rescue nil
      parsed = body.try { |text| JSON.parse(text) rescue nil }
      parsed && parsed.as_h? ? parsed : nil
    end

    private def text(value : JSON::Any?) : String?
      value.try(&.as_s?).try(&.strip.presence)
    end

    private def json(response : HTTP::Server::Response, status : Int32, body) : Nil
      response.status_code = status
      response.content_type = "application/json"
      response.print(body.to_json)
    end

    private def error(response : HTTP::Server::Response, status : Int32, code : String, message : String) : Nil
      json(response, status, {error: {code: code, message: message}})
    end

    # Replaces this process with a fresh start of the same binary, which now finds the bootstrap file.
    def self.restart : Nil
      STDOUT.flush
      STDERR.flush
      Process.exec(Process.executable_path || PROGRAM_NAME, ARGV)
    end
  end
end
