require "uri"

module JoobQUI
  # crystal-db's pool defaults are unbounded (any number of connections) with one idle, which a burst turns into a
  # connection storm and then into a pile of reconnects. `DATABASE_URL` is given these limits unless its query string
  # already sets them; `JOOBQUI_DB_POOL_SIZE`, `JOOBQUI_DB_IDLE_POOL_SIZE` and `JOOBQUI_DB_CHECKOUT_TIMEOUT` (seconds) change the
  # defaults. A value in the URL wins.
  def self.database_configured?(env = ENV) : Bool
    !env["DATABASE_URL"]?.try(&.strip.presence).nil?
  end

  # The tasks that read or write accounts, which live in PostgreSQL.
  ACCOUNT_TASKS = %w[accounts:create accounts:role accounts:erase accounts:mfa:reset invites:create]

  # Why this process cannot run without PostgreSQL, or nil when it can. The web process keeps its accounts, API tokens
  # and saved settings there (without it nobody could sign in), `migrate` has nothing to migrate and the account tasks
  # have nothing to change. A `--worker`, `--demo-worker`, `doctor`, `keyspace:migrate` and the `sdk:*` tasks need only
  # Redis.
  def self.database_missing(argv : Array(String), env = ENV) : String?
    return if database_configured?(env)
    what = if argv.empty?
             "the server keeps its accounts, API tokens and saved settings in PostgreSQL, so nobody could sign in without it"
           elsif argv == ["migrate"]
             "there is no database to migrate"
           elsif ACCOUNT_TASKS.includes?(argv.first)
             "#{argv.first} changes accounts, which live in PostgreSQL"
           end
    return unless what
    "DATABASE_URL is not set: #{what}. Set it to a PostgreSQL database (postgres://user:password@host:5432/joobqui; " \
    "an empty database is enough, the server creates its tables)."
  end

  def self.database_url(env = ENV) : String
    url = env["DATABASE_URL"]?.try(&.strip.presence) || "postgres://localhost:5432/joobqui_unconfigured"
    uri = URI.parse(url)
    params = uri.query_params
    max = env["JOOBQUI_DB_POOL_SIZE"]?.try(&.to_i?).try { |n| n.clamp(2, 500) } || 20
    idle = env["JOOBQUI_DB_IDLE_POOL_SIZE"]?.try(&.to_i?).try { |n| n.clamp(1, 500) } || Math.min(max, 10)
    wait = env["JOOBQUI_DB_CHECKOUT_TIMEOUT"]?.try(&.to_f?).try { |n| n.clamp(0.1, 300.0) } || 5.0
    # No connection is opened when the schema is defined (at load): the first query connects, inside `Boot.retry`, so a
    # PostgreSQL that is not up yet is waited for (JOOBQUI_BOOT_WAIT_SECONDS) instead of crashing the start.
    {"max_pool_size" => max.to_s, "max_idle_pool_size" => idle.to_s, "initial_pool_size" => "0", "checkout_timeout" => wait.to_s}.each do |name, value|
      params[name] = value unless params.has_key?(name)
    end
    uri.query = params.to_s
    uri.to_s
  end
end
