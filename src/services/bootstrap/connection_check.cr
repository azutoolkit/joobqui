require "cql" # registers the postgres:// driver
require "db"
require "json"
require "redis"
require "uri"
require "../../initializers/redis/config"

module JoobQUI::Bootstrap
  # Tries the connections the wizard was given, with a deadline, and says what went wrong in words that never hold
  # the password or the URL.
  module ConnectionCheck
    TIMEOUT = 5.seconds

    record Result, ok : Bool, message : String do
      include JSON::Serializable
    end

    REDIS_NAMES = %w[REDIS_URL REDIS_HOST REDIS_PORT REDIS_USER REDIS_PASS REDIS_TLS REDIS_TLS_VERIFY REDIS_CA_FILE]

    def self.redis(values : Hash(String, String), cap : Int32? = nil) : Result
      config = RedisConfig.from_env(values.select(REDIS_NAMES))
      secrets = [values["REDIS_PASS"]?, values["REDIS_URL"]?].compact
      within("Redis", secrets, cap: cap) do
        client = config.client(connect_timeout: TIMEOUT, command_timeout: TIMEOUT)
        begin
          client.ping
          version = client.info("server")["redis_version"]?.to_s
          if too_old?(version)
            Result.new(false, "Redis #{version} is too old: JoobQ needs Redis 6.2 or newer.")
          else
            Result.new(true, version.empty? ? "Connected." : "Connected to Redis #{version}.")
          end
        ensure
          client.close
        end
      rescue ex
        raise ex unless certificate_refused?(ex)
        Result.new(false, certificate_refused(config.host))
      end
    rescue ex : RedisConfig::Invalid
      Result.new(false, ex.message.to_s)
    end

    # OpenSSL's text does not say whether the chain, the validity dates or the host name failed, so the message names
    # the causes. Only a failed connection or handshake counts, not a reply the server sent.
    def self.certificate_refused?(ex : Exception) : Bool
      (ex.is_a?(::Redis::CannotConnectError) || ex.is_a?(OpenSSL::SSL::Error)) && ex.message.to_s.includes?("certificate verify failed")
    end

    def self.certificate_refused(host : String) : String
      "Redis: the server's certificate was refused: it is not trusted (check REDIS_CA_FILE), has expired, or was not " \
      "issued for the host name #{host.gsub(/[^[:print:]]/, "")} (check REDIS_HOST or the URL, or the server's certificate names)."
    end

    def self.postgres(url : String, cap : Int32? = nil) : Result
      uri = URI.parse(url) rescue nil
      return Result.new(false, "The PostgreSQL URL must start with postgres:// or postgresql://.") unless uri && {"postgres", "postgresql"}.includes?(uri.scheme)
      within("PostgreSQL", secrets: [url, uri.password.to_s], cap: cap) do
        DB.open(url) do |db|
          version = db.scalar("SHOW server_version").to_s
          Result.new(true, "Connected to PostgreSQL #{version}.")
        end
      end
    end

    # Runs *block* in a fiber and gives up after TIMEOUT. An error's text is kept (it names the cause, such as a refused
    # password or an unknown database) with every secret it might echo removed.
    @@running = Atomic(Int32).new(0)

    # Checks started and not yet ended, including those `within` stopped waiting for (their fiber still runs until the
    # client's own timeouts end it): callers cap how many they start.
    def self.running : Int32
      @@running.get
    end

    # Too many checks are running (`within` with *cap*).
    class Busy < Exception
    end

    # Takes one of *cap* slots at once (increment and check in one step); false when none is free.
    def self.claim(cap : Int32) : Bool
      loop do
        current = @@running.get
        return false if current >= cap
        return true if @@running.compare_and_set(current, current + 1)[1]
      end
    end

    # With *cap*, raises `Busy` instead of starting when that many checks are running already.
    def self.within(what : String, secrets : Array(String) = [] of String, cap : Int32? = nil, &block : -> Result) : Result
      done = ::Channel(Result).new(1)
      if limit = cap
        raise Busy.new unless claim(limit)
      else
        @@running.add(1)
      end
      spawn do
        begin
          done.send(begin
            block.call
          rescue ex
            Result.new(false, "#{what}: #{scrub(ex.message || ex.class.name, secrets)}")
          end)
        ensure
          @@running.sub(1)
        end
      end
      select
      when result = done.receive
        result
      when timeout(TIMEOUT + 1.second)
        Result.new(false, "#{what} did not answer within #{TIMEOUT.total_seconds.to_i} seconds.")
      end
    end

    def self.too_old?(version : String) : Bool
      major, minor = version.split('.').first(2).map(&.to_i?) + [nil, nil]
      return false unless major && minor
      {major, minor} < {6, 2}
    end

    def self.scrub(text : String, secrets : Array(String)) : String
      secrets.reject(&.empty?).sort_by(&.size).reverse.each { |secret| text = text.gsub(secret, "[hidden]") }
      text = text.gsub(/[a-z]+:\/\/[^\s]+/i, "[url]")
      text.size > 300 ? "#{text[0, 300]}…" : text
    end
  end
end
