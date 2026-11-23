require "http/server"
require "openssl"
require "json"
require "log"
require "sync/mutex"
require "uri"
require "../bootstrap"
require "./setup_code"
require "./connection_check"
require "./connector"
require "../../handlers/static_ui_handler"

module JoobQUI::Bootstrap
  # The server a self-hosted web process runs while it has no configuration: no Redis, no PostgreSQL, no Azu stack.
  # It serves the console (whose /setup page is the wizard), the health check (as `setup_required`) and
  # `/api/v1/setup*`; every other API call answers 503 `setup_required` and every other path redirects to the wizard.
  # Finishing saves the bootstrap file and restarts the process into the real server (`Process.exec`).
  class SetupServer
    Log = ::Log.for("joobqui.setup")

    PREFIX = "/api/v1/setup"
    # The names the wizard writes; a name the operator already set in the environment is shown locked and not saved.
    WIZARD_NAMES = %w[JOOBQUI_PUBLIC_URL DATABASE_URL] + ConnectionCheck::REDIS_NAMES

    # Addresses the wizard offers in its fields (an operator's hint, such as a Compose file's service names): never
    # saved by themselves, and shown without a password.
    SUGGEST_REDIS_ENV    = "JOOBQUI_SETUP_SUGGEST_REDIS_URL"
    SUGGEST_DATABASE_ENV = "JOOBQUI_SETUP_SUGGEST_DATABASE_URL"

    # The console's policy, without framing. `script-src` is completed with the hashes of the build's inline
    # scripts (ScriptPolicy).
    CONSOLE_POLICY = ["default-src 'self'", "script-src 'self'", "style-src 'self' 'unsafe-inline'", "img-src 'self' data:",
                      "font-src 'self' data:", "connect-src 'self'", "frame-ancestors 'none'"]

    getter code : SetupCode

    def initialize(@store : Store, @env : Hash(String, String) | ENV.class = ENV, @code : SetupCode = SetupCode.new,
                   @restart : Proc(Nil) = -> { SetupServer.restart }, ui_dir : String = SetupServer.ui_dir,
                   @dev_origins : Bool = {{ flag?(:dev_bypass) }}, @connector : Connector? = nil,
                   @license_required : Bool = false, @enrollment_problem : String? = nil,
                   @pause : Proc(Time::Span, Nil)? = nil, @trial_keys : Hash(String, Bytes)? = nil)
      @ui_dir = ui_dir
      @ui = Api::StaticUi.new(ui_dir)
      @lock = Sync::Mutex.new
      @completed = false
      @session = nil.as(DeviceSession?)
      @connected = nil.as(Connector::Connected?)
      # Trial mode: the organization's trial Pro key stands in for the licence (`Licensing::Settings.trial`). Set in
      # the environment already, or pasted in the wizard (`/trial`), which saves it with the connections.
      @trial = nil.as(Licensing::Settings?)
      @trial_key = nil.as(String?)
      @trial = Licensing::Settings.trial(@env, @trial_keys) if @license_required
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
      if status = PROBES[path]?
        return probe(request, response, *status)
      end
      if path == PREFIX || path.starts_with?("#{PREFIX}/")
        return api(context, path[PREFIX.size..])
      end
      if path.starts_with?("/api/")
        return error(response, 503, "setup_required", "This server is not set up yet: open it in a browser and follow the setup.")
      end
      if path == "/ui" || path.starts_with?("/ui/")
        context.response.headers["Content-Security-Policy"] = ScriptPolicy.apply(CONSOLE_POLICY, @ui_dir)
        return @ui.call(context)
      end
      response.status_code = 302
      response.headers["Location"] = "/ui/setup"
    end

    # Liveness and readiness: the process is up, but nothing is ready until setup is done.
    PROBES = {"/healthz" => {200, "ok"}, "/readyz" => {503, "setup_required"}}

    private def probe(request : HTTP::Request, response : HTTP::Server::Response, status : Int32, state : String) : Nil
      case request.method
      when "GET"
        json(response, status, {status: state})
      when "HEAD"
        response.status_code = status
        response.content_type = "application/json"
      else
        response.headers["Allow"] = "GET, HEAD"
        error(response, 405, "method_not_allowed", "Use GET or HEAD.")
      end
    end

    private def api(context : HTTP::Server::Context, rest : String) : Nil
      request = context.request
      response = context.response
      verified = @code.valid_session?(request.cookies[SetupCode::COOKIE]?.try(&.value))

      if request.method == "GET" && rest.empty?
        return json(response, 200, status(verified))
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
      when "/connect"
        return error(response, 401, "setup_code_required", "Enter the setup code first.") unless verified
        connect_start(response, body)
      when "/trial"
        return error(response, 401, "setup_code_required", "Enter the setup code first.") unless verified
        trial_start(response, body)
      else
        error(response, 404, "not_found", "No such setup step.")
      end
    end

    # Trial mode: takes the organization's 14-day trial Pro key in place of a licence. Only a genuine trial key is
    # accepted (a paid key belongs to a connected deployment); an expired one is refused here, since a new server has
    # nothing to gain from it. Never logged, never echoed back.
    private def trial_start(response : HTTP::Server::Response, body : JSON::Any) : Nil
      key = text(body["key"]?) || return error(response, 422, "invalid_trial_key", "Paste the trial key.")
      return error(response, 422, "invalid_trial_key", "That is too long to be a trial key.") if key.bytesize > 4096
      settings = Licensing::Settings.trial({Licensing::Settings::TRIAL_KEY_ENV => key}, @trial_keys)
      claims = settings.try(&.trial)
      unless settings && claims
        return error(response, 422, "invalid_trial_key", "That is not a JoobQ Pro trial key. Copy it again from Deployments & licensing on app.joobq.io; a paid key cannot be used here.")
      end
      if claims.expired?
        return error(response, 422, "trial_key_expired", "This trial key expired on #{claims.expires_at.to_s("%Y-%m-%d")}. Sign in with JoobQ to connect a paid licence.")
      end
      @lock.synchronize do
        @trial = settings
        @trial_key = key
      end
      Log.info { "Trial key accepted (organization #{settings.organization_id}, until #{claims.expires_at.to_s("%Y-%m-%d")})." }
      json(response, 200, status(true))
    end

    private def trial_state : NamedTuple(organization_id: String, expires_at: Int64, ended: Bool)?
      settings = @lock.synchronize { @trial } || return nil
      claims = settings.trial || return nil
      {organization_id: settings.organization_id.to_s, expires_at: claims.expires_at.to_unix_ms, ended: claims.expired?}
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
      # What an earlier save holds counts too (another replica on the volume saved a trial key).
      saved_trial = existing.try(&.values[Licensing::Settings::TRIAL_KEY_ENV]?).try { |key| Licensing::Settings.trial({Licensing::Settings::TRIAL_KEY_ENV => key}, @trial_keys) }
      if @completed || (existing && !Bootstrap.setup_required?(existing, [] of String, @env, @license_required, trial: !(@trial || saved_trial).nil?))
        # Already saved (a repeated call, or another replica on the same volume): restart into it.
        json(response, 202, {restarting: true})
        schedule_restart(response) unless @completed
        @completed = true
        return
      end
      connected = @connected # under @lock (complete holds it)
      if @license_required && connected.nil? && @trial.nil?
        return error(response, 422, "connect_required", "Sign in with JoobQ first: the server needs your organization's licence, or its trial key.")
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
      # A pasted trial key is saved with the connections and reaches the next start's environment like them. A
      # connected licence makes it moot: it is not saved then.
      if connected.nil? && (key = @trial_key)
        saved[Licensing::Settings::TRIAL_KEY_ENV] = key
      end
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

    # "Sign in with JoobQ": asks the portal for a device code for the public address, shows the user code (here and in
    # the log) and polls in a fiber until the admin approved it on the portal; the licence is then saved at once. Asking
    # again replaces a code that is still pending ("get a new code"). The browser never has to reach this server from
    # the portal: the public address is the licence's, used for sign-in redirects later.
    private def connect_start(response : HTTP::Server::Response, body : JSON::Any) : Nil
      connector = @connector || return error(response, 404, "connect_unavailable", "This build does not connect to JoobQ.")
      problems = {} of String => String
      origin = public_url(body["public_url"]?.try(&.as_s?), problems) || return error(response, 422, "invalid_public_url", problems["public_url"])
      seed = installation_seed
      authorization = begin
        connector.authorize(origin, @env["JOOBQUI_DEPLOYMENT_NAME"]? || "", connector.public_key(seed))
      rescue ex : Connector::Refused
        Log.warn { "Connecting to JoobQ failed: #{ex.code}" }
        return error(response, 502, ex.code, ex.message.to_s)
      end
      session = DeviceSession.new(connector, authorization, origin, seed, @pause)
      previous = @lock.synchronize do
        old = @session
        @session = session
        old
      end
      previous.try(&.cancel)
      DeviceSession.announce(authorization)
      spawn(name: "joobqui-setup-connect") { poll(session) }
      json(response, 200, status(true))
    end

    private def poll(session : DeviceSession) : Nil
      session.run do |connected|
        begin
          keep_license(connected, session.seed)
        rescue ex : Invalid
          Log.error { "Connected to JoobQ, but the licence could not be saved: #{ex.message}" }
          raise Connector::Refused.new("data_dir_not_writable", "The licence could not be saved.")
        end
      end
      Log.info { "Connecting to JoobQ ended: #{session.status}#{session.error.try { |code| " (#{code})" }}." } unless session.status == "connected"
    rescue ex
      Log.error { "Connecting to JoobQ stopped (#{ex.class.name})." }
    end

    # The installation key the wizard uses: the saved one when there is one (a reconnect keeps it), else a new one.
    private def installation_seed : Bytes
      @lock.synchronize do
        @seed ||= ((@store.load rescue nil).try(&.installation_seed) || Random::Secure.random_bytes(32))
      end
    end

    @seed : Bytes? = nil

    # Saves the licence and the installation key at once (with whatever was saved before), so a wizard left half-way
    # keeps them: the portal has already registered the deployment, and its secret exists nowhere else.
    private def keep_license(result : Connector::Connected, seed : Bytes) : Nil
      @lock.synchronize do
        existing = @store.load rescue nil
        @store.save(existing.try(&.values) || {} of String => String, result.license_key, Base64.strict_encode(seed))
        @connected = result
      end
      Log.info { "Connected to JoobQ (organization #{result.organization_id})." }
    end

    private def connect_state : NamedTuple(status: String, user_code: String, verification_uri: String, verification_uri_complete: String, expires_in: Int32, error: String?)?
      session = @lock.synchronize { @session } || return nil
      auth = session.authorization
      {status: session.status, user_code: auth.user_code, verification_uri: auth.verification_uri,
       verification_uri_complete: auth.verification_uri_complete, expires_in: session.expires_in, error: session.error}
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
        connected:           verified ? connected.try { |c| {organization_id: c.organization_id, organization_name: c.organization_name, tier: c.tier, origin: c.origin} } : nil,
        connect:             verified ? connect_state : nil,
        trial:               verified ? trial_state : nil,
        enrollment_error:    verified ? @enrollment_problem : nil,
        suggested:           verified ? suggested : nil,
      }
    end

    # What the wizard prefills (`SUGGEST_REDIS_ENV`, `SUGGEST_DATABASE_ENV`), each nil when unset, not a URL of its kind
    # or set by the environment already (the console then shows the field locked: the same names as there). A password in the URL is dropped: the admin
    # types it.
    def suggested : NamedTuple(redis_url: String?, database_url: String?)
      redis = %w[REDIS_URL REDIS_HOST REDIS_PORT REDIS_PASS].any? { |name| Bootstrap.set?(@env, name) } ? nil : SetupServer.suggestion(@env[SUGGEST_REDIS_ENV]?, %w[redis rediss])
      database = Bootstrap.set?(@env, "DATABASE_URL") ? nil : SetupServer.suggestion(@env[SUGGEST_DATABASE_ENV]?, %w[postgres postgresql])
      {redis_url: redis, database_url: database}
    end

    # *raw* as a URL of one of *schemes* with a host, without its password, query or fragment; nil otherwise. The user
    # part is returned as it is, to anyone who can open the setup page: the suggestion variables are documented as
    # carrying no secret (a user name, never a password or a token in its place).
    def self.suggestion(raw : String?, schemes : Array(String)) : String?
      text = raw.try(&.strip.presence) || return nil
      uri = URI.parse(text) rescue return nil
      return nil unless uri.scheme.try(&.downcase).in?(schemes) && uri.host.presence
      uri.password = nil
      uri.query = nil
      uri.fragment = nil
      uri.to_s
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
