module JoobQUI::ControlPlane
  # No request of the serving portal waits on the database longer than this (milliseconds). A statement that runs
  # past it (a lock nobody released, a query gone wrong) is cancelled by PostgreSQL and the request answers an error,
  # instead of holding one of the pool's connections until the pool is empty. It is a startup parameter of every
  # connection `serve` opens; `migrate` and the other commands set none, since their statements may take longer. The
  # passes that set a shorter limit of their own (`SET LOCAL`) keep it, and a value in DATABASE_URL wins.
  STATEMENT_TIMEOUT_MS = 30_000

  abstract class MetricsSource
    abstract def render : String
  end

  class Configuration
    getter database_url : String
    getter port : Int32
    getter metrics_token : String
    getter box : SecretBox

    # Whether *name* is set, directly or as a file.
    def self.given?(env, name : String) : Bool
      !env[name]?.to_s.strip.empty? || !env["#{name}_FILE"]?.to_s.strip.empty?
    end

    def self.secret(env, name : String) : String
      direct, file = env[name]?, env["#{name}_FILE"]?
      raise ArgumentError.new("Set either #{name} or #{name}_FILE") if direct && file
      value = file ? File.read(file).strip : direct.to_s
      raise ArgumentError.new("Missing #{name} or #{name}_FILE") if value.empty?
      value
    rescue IO::Error
      raise ArgumentError.new("Cannot read #{name}_FILE")
    end

    def self.database_uri(value : String) : URI
      URI.parse(value)
    rescue URI::Error | ArgumentError
      raise ArgumentError.new("Invalid DATABASE_URL")
    end

    def initialize(env = ENV, serving : Bool = false)
      @box = SecretBox.new(Configuration.secret(env, "JOOBQUI_ENCRYPTION_KEYS"))
      # With Authly a machine client with `metrics:read` scrapes /metrics; the static token stays an option (it is what
      # the Render blueprint generates and the runbook tells Prometheus to send), and is required without Authly.
      metrics_given = Configuration.given?(env, "JOOBQUI_METRICS_TOKEN")
      @metrics_token = env["JOOBQUI_AUTH_MODE"]? == "authly" && !metrics_given ? "" : Configuration.secret(env, "JOOBQUI_METRICS_TOKEN")
      raise ArgumentError.new("Metrics token must contain at least 32 characters") if (env["JOOBQUI_AUTH_MODE"]? != "authly" || metrics_given) && @metrics_token.size < 32
      uri = Configuration.database_uri(Configuration.secret(env, "DATABASE_URL"))
      raise ArgumentError.new("DATABASE_URL must be PostgreSQL") unless {"postgres", "postgresql"}.includes?(uri.scheme)
      params = uri.query_params
      # A URL must not silently bypass the configured connection budget.
      %w[max_pool_size max_idle_pool_size initial_pool_size checkout_timeout connect_timeout].each { |k| params.delete(k) if params.has_key?(k) }
      size = (env["JOOBQUI_DB_POOL_SIZE"]? || "20").to_i
      raise ArgumentError.new("JOOBQUI_DB_POOL_SIZE must be 2..100") unless (2..100).includes?(size)
      params["max_pool_size"] = size.to_s
      params["max_idle_pool_size"] = Math.min(size, 5).to_s
      params["initial_pool_size"] = "1"
      params["checkout_timeout"] = "5"
      params["connect_timeout"] = "5"
      params["statement_timeout"] = STATEMENT_TIMEOUT_MS.to_s if serving && !params.has_key?("statement_timeout")
      uri.query = params.to_s
      @database_url = uri.to_s
      @port = (env["PORT"]? || "4000").to_i
      raise ArgumentError.new("PORT must be 1..65535") unless (1..65535).includes?(@port)
    end
  end
end
