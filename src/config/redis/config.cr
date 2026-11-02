require "uri"
require "openssl"
require "redis"

module JoobQUI
  # How this process reaches Redis, read from the environment so that every connection the console makes itself
  # (the API's pool, the live stream's blocking readers, the JoobQ store it installs) uses the same settings.
  #
  #   REDIS_URL         redis://[user:password@]host[:port][/db], rediss:// for TLS, unix:///path/to.sock[?db=N]
  #   REDIS_HOST/PORT   the host and the port; each overrides the one in REDIS_URL
  #   REDIS_USER        ACL user name (Redis 6+); overrides the one in REDIS_URL
  #   REDIS_PASS        password; overrides the one in REDIS_URL
  #   REDIS_TLS         true to connect over TLS (also implied by rediss://)
  #   REDIS_TLS_VERIFY  verify the server certificate (default true)
  #   REDIS_CA_FILE     PEM file with the certificate authorities to trust instead of the system's
  #
  # A password with characters that mean something in a URL (`@ / : ? # %`) must be percent-encoded inside REDIS_URL;
  # REDIS_PASS takes it as it is.
  #
  # The password never appears in `to_s`, `inspect` or an error message, and neither does the URL.
  class RedisConfig
    # The environment asks for something that cannot work. The message names the variable and never a value that
    # may hold a secret.
    class Invalid < Exception
    end

    getter host : String
    getter port : Int32
    getter user : String?
    getter password : String?
    getter database : Int32?
    getter unixsocket : String?
    getter tls : Bool
    getter tls_verify : Bool
    getter ca_file : String?
    # REDIS_URL was given: JoobQ's own store reads only REDIS_HOST, REDIS_PORT and REDIS_PASS, so a URL has to be applied by
    # installing a store for these settings, even when it asks for nothing but a host.
    getter? url_given : Bool

    TRUE_WORDS  = %w[true 1 yes on]
    FALSE_WORDS = %w[false 0 no off]

    def initialize(@host = "localhost", @port = 6379, @user = nil, @password = nil, @database = nil, @unixsocket = nil,
                   @tls = false, @tls_verify = true, @ca_file = nil, @url_given = false)
      raise Invalid.new("Redis host is empty") if @host.empty?
      raise Invalid.new("Redis port #{@port} is outside 1 to 65535") unless (1..65535).includes?(@port)
      raise Invalid.new("Redis database #{@database} cannot be negative") if (@database || 0) < 0
      raise Invalid.new("A Redis unix socket cannot use TLS") if @unixsocket && @tls
      if (path = @ca_file)
        raise Invalid.new("REDIS_CA_FILE is set but TLS is off (set REDIS_TLS=true or use rediss://)") unless @tls
        raise Invalid.new("REDIS_CA_FILE #{path.inspect} is not a readable file") unless File.file?(path) && File::Info.readable?(path)
      end
    end

    @@current : RedisConfig?

    # The settings of this process, read once from the real environment (the first call fails fast on a bad value).
    def self.current : RedisConfig
      @@current ||= from_env
    end

    def self.current=(config : RedisConfig?)
      @@current = config
    end

    def self.from_env(env : Hash(String, String) | ENV.class = ENV) : RedisConfig
      host = "localhost"
      port = 6379
      user = password = database = unixsocket = nil
      tls = false

      url = text(env, "REDIS_URL")
      if url
        uri = begin
          URI.parse(url)
        rescue URI::Error | OverflowError | ArgumentError
          raise Invalid.new("REDIS_URL is not a valid URL (the value is not shown: it may hold a password)")
        end
        case uri.scheme
        when "redis"  then tls = false
        when "rediss" then tls = true
        when "unix"   then unixsocket = uri.path.presence || raise Invalid.new("REDIS_URL unix:// needs a socket path")
        else               raise Invalid.new("REDIS_URL must start with redis://, rediss:// or unix:// (the value is not shown: it may hold a password)")
        end
        if unixsocket
          database = uri.query_params["db"]?.try { |db| integer("REDIS_URL db", db) }
        else
          host = (uri.host.presence || raise Invalid.new("REDIS_URL has no host (the value is not shown: it may hold a password)")).strip("[]")
          port = uri.port || 6379
          database = uri.path.lstrip('/').presence.try { |db| integer("REDIS_URL database", db) }
        end
        user = uri.user.presence
        password = uri.password.presence
      end

      text(env, "REDIS_HOST").try do |value|
        host = value
        unixsocket = nil
      end
      text(env, "REDIS_PORT").try { |value| port = integer("REDIS_PORT", value) }
      text(env, "REDIS_USER").try { |value| user = value }
      text(env, "REDIS_PASS").try { |value| password = value }
      if flag = text(env, "REDIS_TLS")
        wanted = boolean("REDIS_TLS", flag)
        raise Invalid.new("REDIS_URL says rediss:// (TLS) but REDIS_TLS=false") if !wanted && url.try(&.starts_with?("rediss://"))
        tls = wanted
      end
      verify = text(env, "REDIS_TLS_VERIFY").try { |value| boolean("REDIS_TLS_VERIFY", value) }
      new(host, port, user, password, database, unixsocket, tls, verify.nil? ? true : verify, text(env, "REDIS_CA_FILE"), !url.nil?)
    end

    # Whether anything beyond JoobQ's own REDIS_HOST, REDIS_PORT and REDIS_PASS is asked for (a URL, a user, a database, a
    # socket, TLS). If not, JoobQ's store is left alone.
    def extended? : Bool
      !!(@url_given || @user || @database || @unixsocket || @tls)
    end

    # What a log line or a status page may say about this connection: no password, no URL.
    def describe : String
      parts = [@unixsocket || "#{@host}:#{@port}"]
      parts << "db #{@database}" if @database
      parts << "user #{@user}" if @user
      parts << "password set" if @password
      parts << (@tls ? (@tls_verify ? "tls, verified" : "tls, NOT verified") : "plain")
      parts.join(", ")
    end

    def to_s(io : IO) : Nil
      io << "#<JoobQUI::RedisConfig " << describe << '>'
    end

    def inspect(io : IO) : Nil
      to_s(io)
    end

    # The context for the TLS connection, or nil for a plain one. The certificate chain is checked against the CA file
    # (or the system's authorities) unless verification is off. The `redis` shard does not pass a host name to the
    # handshake, so the server's name is not matched against its certificate: point REDIS_CA_FILE at a CA that signs
    # only your Redis if that matters.
    def ssl_context : OpenSSL::SSL::Context::Client?
      return unless @tls

      context = OpenSSL::SSL::Context::Client.new
      context.add_options(OpenSSL::SSL::Options::NO_SSL_V2 | OpenSSL::SSL::Options::NO_SSL_V3)
      @ca_file.try { |path| context.ca_certificates = path }
      context.verify_mode = OpenSSL::SSL::VerifyMode::NONE unless @tls_verify
      context
    end

    # One connection (not pooled), for blocking reads and for tools.
    def client(connect_timeout : Time::Span? = 5.seconds, command_timeout : Time::Span? = nil) : ::Redis
      RedisClient.new(self, connect_timeout, command_timeout).as(::Redis)
    end

    def pool(pool_size : Int32 = 5, pool_timeout : Float64 = 5.0) : ::Redis::PooledClient
      RedisPool.new(self, pool_size, pool_timeout)
    end

    private def self.text(env, name : String) : String?
      env[name]?.try(&.strip).presence
    end

    private def self.integer(name : String, value : String) : Int32
      value.to_i? || raise Invalid.new("#{name} must be a whole number, not #{value.inspect}")
    end

    private def self.boolean(name : String, value : String) : Bool
      word = value.downcase
      return true if TRUE_WORDS.includes?(word)
      return false if FALSE_WORDS.includes?(word)

      raise Invalid.new("#{name} must be true or false, not #{value.inspect}")
    end
  end

  # A `Redis` that knows ACL users. The shard sends `AUTH password`, which authenticates the default user only;
  # with a user name this sends `AUTH user password` each time it (re)connects, then selects the database.
  class RedisClient < ::Redis
    def initialize(config : RedisConfig, connect_timeout : Time::Span? = 5.seconds, command_timeout : Time::Span? = nil)
      @acl_user = config.user
      @acl_password = config.password
      @acl_database = config.database
      if config.user
        super(host: config.host, port: config.port, unixsocket: config.unixsocket, password: nil, database: nil,
          ssl_context: config.ssl_context, connect_timeout: connect_timeout, command_timeout: command_timeout)
      else
        super(host: config.host, port: config.port, unixsocket: config.unixsocket, password: config.password, database: config.database,
          ssl_context: config.ssl_context, connect_timeout: connect_timeout, command_timeout: command_timeout)
      end
    end

    private def connect
      super
      if user = @acl_user
        strategy.command(["AUTH", user, @acl_password.to_s])
        @acl_database.try { |db| strategy.command(["SELECT", db.to_s]) }
      end
    end
  end

  # `Redis::PooledClient` whose connections are `RedisClient`s.
  class RedisPool < ::Redis::PooledClient
    def initialize(config : RedisConfig, pool_size : Int32 = 5, pool_timeout : Float64 = 5.0)
      @pool = ConnectionPool(::Redis).new(capacity: pool_size, timeout: pool_timeout) { RedisClient.new(config).as(::Redis) }
    end
  end
end
