require "http/client"
require "json"
require "log"
require "openssl"
require "socket"
require "uri"
require "../bootstrap"
require "../settings/catalog"

module JoobQUI::Bootstrap
  # A `--worker` started anywhere with only `JOOBQUI_URL` and a join token (`JOOBQUI_JOIN_TOKEN`, or `_FILE`): before
  # anything reads its configuration it fetches the bundle the web process serves (`GET /api/v1/worker-join/config`:
  # the Redis connection, the job payload keys, the settings a worker reads, the licence's signed part and the Pro key),
  # fills every name its own environment leaves unset (the operator's environment always wins), and then follows it:
  # every `REFRESH` it asks again with `If-None-Match`. A new Pro key or licence is applied in place; any other change
  # restarts the worker (drained first) with its original environment; a refused token stops it (exit 1).
  #
  # It acts only on what the server says `CONFIRMATIONS` times in a row (the same changed bundle, or a refusal): behind
  # a load balancer during a rollout some replicas still answer the old bundle, and a proxy can answer 401 for a moment,
  # and neither may make workers restart in turn or stop. Any other answer in between starts the count again, except a
  # `429` (the server holds back an address that asks too often, as many workers behind one NAT can): the worker waits
  # the `Retry-After` it was given and goes on counting. A restart also waits until the process has run
  # `RESTART_SETTLE`, so a worker never restarts again right after a restart.
  #
  # The token is removed from the environment at once and kept in memory (and in the environment remembered for a
  # restart). It is never logged, nor is anything from the bundle.
  #
  # Standard library only: it runs before anything else is loaded.
  class Join
    URL_ENV   = "JOOBQUI_URL"
    TOKEN_ENV = "JOOBQUI_JOIN_TOKEN"
    PATH      = "/api/v1/worker-join/config"
    FORMAT    = /\Ajq_join_[0-9a-f]{64}\z/
    REFRESH   = 60.seconds
    # How many answers in a row must agree before a change or a refusal is acted on, and how often the server is asked
    # while they are being counted.
    CONFIRMATIONS = 3
    CONFIRM_EVERY = 10.seconds
    # The least a process runs before a change of settings restarts it.
    RESTART_SETTLE = 5.minutes
    # The most of an answer that is read (a bundle is a few kilobytes).
    MAX_BYTES = 1 << 20

    Log = ::Log.for("joobqui.join")

    # What is wrong with the configuration (a bad address or token, a server that refuses plain HTTP). Never holds the
    # token.
    class Invalid < Exception
    end

    # The server refused the token: revoked, expired or not one it knows (it answers all of them the same way).
    class Revoked < Exception
    end

    # The server could not be asked or did not answer usefully; trying again later may work.
    class Unavailable < Exception
    end

    # The server asked the worker to slow down (`429`): ask again after *retry_after*.
    class Throttled < Unavailable
      getter retry_after : Time::Span

      def initialize(message : String, @retry_after : Time::Span)
        super(message)
      end
    end

    # What the worker was sent. `values` holds only names a bundle may carry (`Settings::Catalog.worker_names`).
    struct Bundle
      getter values : Hash(String, String)
      getter licence : String?
      getter pro : String?
      getter etag : String?

      def initialize(@values : Hash(String, String), @licence : String?, @pro : String?, @etag : String?)
      end

      def inspect(io : IO) : Nil
        io << "Join::Bundle([redacted])"
      end

      def to_s(io : IO) : Nil
        inspect(io)
      end

      # The same content (the ETag aside).
      def same?(other : Bundle) : Bool
        values == other.values && licence == other.licence && pro == other.pro
      end
    end

    # What the last answers said that would make the worker act (a changed bundle, or nil: the token was refused), and
    # how many in a row said it.
    record Pending, bundle : Bundle?, count : Int32

    # What a refresh found: nothing new, a new licence or Pro key (applied in place), or a change that needs a restart.
    enum Change
      None
      Pro
      Restart
    end

    # One answer of the server: status, ETag, body and the `Retry-After` seconds of a `429`.
    record Answer, status : Int32, etag : String?, body : String, retry_after : Int32? = nil

    # Asks the server, sending the ETag the worker holds (nil: none).
    alias Fetch = Proc(String?, Answer)

    class_property current : Join? = nil

    getter origin : String
    getter bundle : Bundle? = nil
    # Set once the worker restarts or stops: nothing is asked after that.
    @finished = false
    @pending : Pending? = nil
    @settle_said = false
    # The wait a `429` asked for, used once by `next_wait`.
    @asked_wait : Time::Span? = nil

    # Whether this process should join by token: a `--worker` with either variable set (both are then required).
    def self.requested?(argv : Array(String), env : Hash(String, String) | ENV.class = ENV) : Bool
      argv.includes?("--worker") && (Bootstrap.set?(env, URL_ENV) || Bootstrap.set?(env, TOKEN_ENV))
    end

    # Reads the address and the token, and removes the token from *env*. Raises `Invalid`.
    def self.from_env(env : Hash(String, String) | ENV.class = ENV, operator : Set(String) = Bootstrap.operator_environment) : Join
      token = env[TOKEN_ENV]?.try(&.strip.presence)
      env.delete(TOKEN_ENV)
      env.delete("#{TOKEN_ENV}_FILE")
      url = env[URL_ENV]?.try(&.strip.presence)
      raise Invalid.new("#{URL_ENV} and #{TOKEN_ENV} are both needed to join a server; only one is set.") unless url && token
      raise Invalid.new("#{TOKEN_ENV} is not a join token (they start with jq_join_); make one in Settings → Workers.") unless FORMAT.matches?(token)
      new(origin(url), token, operator)
    end

    # The scheme, host and port of *url*: https, or http only to this host (a token must not cross a network in clear).
    def self.origin(url : String) : String
      uri = URI.parse(url) rescue raise Invalid.new("#{URL_ENV} is not a URL.")
      scheme = uri.scheme.try(&.downcase)
      host = uri.host.try(&.presence) || raise Invalid.new("#{URL_ENV} must be the server's address, such as https://joobq.example.com.")
      raise Invalid.new("#{URL_ENV} must be only the server's address, without a path or a query.") unless uri.path.in?("", "/") && uri.query.nil? && uri.user.nil?
      unless scheme == "https" || (scheme == "http" && loopback_host?(host))
        raise Invalid.new("#{URL_ENV} must be an https:// address (http:// only to this host): the join token must not travel in clear.")
      end
      "#{scheme}://#{uri.host}#{uri.port ? ":#{uri.port}" : ""}"
    end

    def self.loopback_host?(host : String) : Bool
      name = host.downcase.lchop('[').rchop(']')
      return true if name == "localhost"
      Socket::IPAddress.new(name, 0).loopback?
    rescue Socket::Error
      false
    end

    # *fetch* is the transport (specs pass one); the default asks *origin* over HTTP(S).
    # *clock* is the monotonic clock `RESTART_SETTLE` is measured with (specs move it).
    def initialize(@origin : String, token : String, @operator : Set(String) = Set(String).new, fetch : Fetch? = nil,
                   @clock : Proc(Time::Instant) = -> { Time.instant })
      @fetch = fetch || Join.http(@origin, token)
      @started = @clock.call
    end

    def inspect(io : IO) : Nil
      io << "Bootstrap::Join(" << @origin << ")"
    end

    # The default transport. The token goes only in the Authorization header of a request to *origin*.
    def self.http(origin : String, token : String) : Fetch
      uri = URI.parse(origin)
      ->(etag : String?) {
        headers = HTTP::Headers{"Authorization" => "Bearer #{token}", "Accept" => "application/json", "User-Agent" => "joobqui-worker"}
        headers["If-None-Match"] = etag if etag
        client = HTTP::Client.new(uri)
        client.connect_timeout = 10.seconds
        client.read_timeout = 15.seconds
        begin
          client.get(PATH, headers: headers) do |response|
            body = response.body_io?.try { |io| String.build { |text| IO.copy(io, text, MAX_BYTES + 1) } } || ""
            raise Unavailable.new("the server's answer is too large") if body.bytesize > MAX_BYTES
            Answer.new(response.status_code, response.headers["ETag"]?, body, response.headers["Retry-After"]?.try(&.strip.to_i?))
          end
        ensure
          client.close
        end
      }
    end

    # Asks once. nil when the server says the copy the worker holds (*etag*) is current. Raises `Revoked`, `Invalid`
    # (the server refuses this transport) or `Unavailable`.
    def fetch(etag : String? = nil) : Bundle?
      answer = begin
        @fetch.call(etag)
      rescue ex : Unavailable
        raise ex
      rescue ex : IO::Error | Socket::Error | OpenSSL::Error | URI::Error
        raise Unavailable.new("#{@origin} could not be reached (#{ex.class.name})")
      end
      case answer.status
      when 200 then Join.parse(answer.body, answer.etag)
      when 304 then nil
      when 401 then raise Revoked.new("#{@origin} refused the join token: it was revoked, has expired or is not known there")
      when 403 then raise Invalid.new("#{@origin} refused to serve the join bundle over this connection (it needs HTTPS)")
      when 404 then raise Invalid.new("#{@origin} does not serve worker join tokens (is it a JoobQUI self-hosted server of this version or later?)")
      when 429
        wait = (answer.retry_after || CONFIRM_EVERY.total_seconds.to_i).clamp(1, REFRESH.total_seconds.to_i * 5).seconds
        raise Throttled.new("#{@origin} asked this address to slow down (429; asking again in #{wait.total_seconds.to_i}s)", wait)
      else raise Unavailable.new("#{@origin} answered #{answer.status}")
      end
    end

    # A bundle as sent: version 1, only names a bundle may carry (others are ignored, and counted in the log).
    def self.parse(body : String, etag : String?) : Bundle
      json = JSON.parse(body)
      raise Unavailable.new("the server sent a bundle of another version") unless json["v"]?.try(&.as_i?) == 1
      allowed = Settings::Catalog.worker_names
      values = {} of String => String
      ignored = 0
      json["values"]?.try(&.as_h?).try &.each do |name, value|
        text = value.as_s?
        if text && allowed.includes?(name)
          values[name] = text
        else
          ignored += 1
        end
      end
      Log.warn { "Ignored #{ignored} value(s) of the bundle a worker does not take." } if ignored > 0
      Bundle.new(values, json["licence"]?.try(&.as_s?).try(&.presence), json["pro"]?.try(&.as_s?).try(&.presence), etag)
    rescue ex : JSON::ParseException | TypeCastError | KeyError
      raise Unavailable.new("the server sent a bundle that cannot be read")
    end

    # The first fetch, before anything reads the configuration: waits for the server like the start waits for
    # PostgreSQL and Redis (pauses 1 to 8 s, up to *wait*), then fills *env*. Raises `Revoked`, `Invalid`, or
    # `Unavailable` once *wait* has passed.
    def start(env : Hash(String, String) | ENV.class = ENV, wait : Time::Span = Join.wait(env),
              pause : Proc(Time::Span, Nil) = ->(span : Time::Span) { sleep span; nil }) : Array(String)
      deadline = Time.instant + wait
      delay = 1.second
      bundle = loop do
        begin
          break fetch || raise Unavailable.new("#{@origin} answered 304 to a first request")
        rescue ex : Unavailable
          span = ex.is_a?(Throttled) ? Math.max(delay, ex.retry_after) : delay
          raise ex if Time.instant + span > deadline
          Log.warn { "Fetching the join bundle failed (#{ex.message}); trying again in #{span.total_seconds.to_i}s" }
          pause.call(span)
          delay = Math.min(delay * 2, 8.seconds)
        end
      end
      @bundle = bundle
      Join.current = self
      apply(bundle, env)
    end

    # `JOOBQUI_BOOT_WAIT_SECONDS` of the worker's own environment (the bundle is not there yet), 60 by default.
    def self.wait(env : Hash(String, String) | ENV.class = ENV) : Time::Span
      (env["JOOBQUI_BOOT_WAIT_SECONDS"]?.try(&.strip.to_i?) || 60).clamp(0, 3600).seconds
    end

    # Fills every name of *bundle* that *env* does not set. Returns the names it filled. A value holding a control
    # character (a NUL, a line break) is skipped with a warning: no setting has one, and the environment cannot hold a NUL.
    def apply(bundle : Bundle, env : Hash(String, String) | ENV.class = ENV) : Array(String)
      bundle.values.compact_map do |name, value|
        next if @operator.includes?(name) || Bootstrap.set?(env, name)
        if value.each_char.any?(&.control?)
          Log.warn { "Ignored #{name} from the join bundle: its value holds a control character." }
          next
        end
        env[name] = value
        name
      end
    end

    # What moving from *old* to *fresh* means for this worker: a value it took from the bundle (the operator's
    # environment does not set it) changed, appeared or went: restart; else a new licence or Pro key: in place.
    def decide(old : Bundle, fresh : Bundle) : Change
      names = (old.values.keys + fresh.values.keys).uniq.reject { |name| @operator.includes?(name) }
      return Change::Restart if names.any? { |name| old.values[name]? != fresh.values[name]? }
      return Change::Pro if old.licence != fresh.licence || old.pro != fresh.pro
      Change::None
    end

    # One refresh: asks with the ETag held, and once `CONFIRMATIONS` answers in a row agree calls *on_pro* (with the
    # new bundle), *on_restart* (not before `RESTART_SETTLE` after the start) or *on_revoked*. Returns the change acted
    # on, `None` when the server's bundle is the one held, and nil when nothing was done (an answer being confirmed, a
    # restart waiting for the settle time, a server that cannot be reached or refuses for another reason: said in the log).
    def refresh(on_pro : Proc(Bundle, Nil), on_restart : Proc(Nil), on_revoked : Proc(Nil)) : Change?
      old = @bundle || return nil
      fresh = begin
        fetch(old.etag)
      rescue ex : Revoked
        return revoked(ex, on_revoked)
      end
      unless fresh # 304: the server's bundle is the one held
        @pending = nil
        return Change::None
      end
      change = decide(old, fresh)
      if change.none?
        @pending = nil
        @bundle = fresh
        return Change::None
      end
      return nil unless confirmed?(fresh)
      return nil if change.restart? && settling?
      @pending = nil
      @bundle = fresh
      case change
      in .restart?
        Log.warn { "The server's settings for workers changed; restarting this worker to apply them." }
        @finished = true
        on_restart.call
      in .pro?
        Log.info { "The server sent a new licence or JoobQ Pro key; applying it." }
        on_pro.call(fresh)
      in .none?
      end
      change
    rescue ex : Throttled
      # Not an answer about the bundle: the count of agreeing answers stands, and the next ask waits as told.
      @asked_wait = ex.retry_after
      Log.warn { "Could not refresh the join bundle (#{ex.message}); keeping the current configuration." }
      nil
    rescue ex : Unavailable | Invalid
      @pending = nil
      Log.warn { "Could not refresh the join bundle (#{ex.message}); keeping the current configuration and trying again in #{REFRESH.total_seconds.to_i}s." }
      nil
    end

    # How long to wait before the next refresh: sooner while answers are being confirmed.
    # A `429`'s `Retry-After` replaces the next wait once.
    def next_wait(every : Time::Span = REFRESH) : Time::Span
      if asked = @asked_wait
        @asked_wait = nil
        return asked
      end
      pending = @pending
      pending && pending.count < CONFIRMATIONS ? Math.min(every, CONFIRM_EVERY) : every
    end

    # Counts *answer* (a changed bundle, or nil for a refusal): true once `CONFIRMATIONS` answers in a row were the same.
    private def confirmed?(answer : Bundle?) : Bool
      count = if (previous = @pending) && Join.same_answer?(previous.bundle, answer)
                previous.count + 1
              else
                1
              end
      @pending = Pending.new(answer, count)
      count >= CONFIRMATIONS
    end

    # Whether two answers say the same: the same bundle, or both a refusal (nil).
    def self.same_answer?(one : Bundle?, other : Bundle?) : Bool
      one && other ? one.same?(other) : one.nil? && other.nil?
    end

    private def settling? : Bool
      left = RESTART_SETTLE - (@clock.call - @started)
      return false unless left > Time::Span.zero
      unless @settle_said
        @settle_said = true
        Log.warn { "The server's settings for workers changed; this worker restarts to apply them once it has run #{RESTART_SETTLE.total_minutes.to_i} minutes (in #{left.total_seconds.ceil.to_i}s)." }
      end
      true
    end

    private def revoked(ex : Revoked, on_revoked : Proc(Nil)) : Nil
      unless confirmed?(nil)
        Log.warn { "#{ex.message} (#{@pending.try(&.count)} of #{CONFIRMATIONS} answers in a row); asking again before stopping." }
        return nil
      end
      Log.error { "JOIN TOKEN REVOKED: #{ex.message}. Stopping this worker (drain, then exit 1); start it with a new token from Settings → Workers." }
      STDERR.puts "ERROR: join token revoked: #{ex.message}. This worker stops."
      @finished = true
      on_revoked.call
      nil
    end

    # Refreshes every *every* in the background (a `--worker`, before `JoobQ.forge`).
    def follow(on_pro : Proc(Bundle, Nil), on_restart : Proc(Nil), on_revoked : Proc(Nil), every : Time::Span = REFRESH) : Nil
      spawn(name: "joobqui-worker-join") do
        until @finished
          sleep next_wait(every)
          begin
            refresh(on_pro, on_restart, on_revoked)
          rescue ex
            Log.warn { "The join bundle refresh failed (#{ex.class.name}); trying again." }
          end
        end
      end
    end
  end
end
