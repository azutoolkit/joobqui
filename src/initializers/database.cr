module JoobQUI
  # crystal-db's pool defaults are unbounded (any number of connections) with one idle, which a burst turns into a
  # connection storm and then into a pile of reconnects. `DATABASE_URL` is given these limits unless its query string
  # already sets them; `JOOBQUI_DB_POOL_SIZE`, `JOOBQUI_DB_IDLE_POOL_SIZE` and `JOOBQUI_DB_CHECKOUT_TIMEOUT` (seconds) change the
  # defaults. A value in the URL wins.
  def self.database_configured?(env = ENV) : Bool
    !env["DATABASE_URL"]?.try(&.strip.presence).nil?
  end

  def self.database_url(env = ENV) : String
    url = env["DATABASE_URL"]?.try(&.strip.presence) || "postgres://localhost:5432/joobqui_unconfigured"
    uri = URI.parse(url)
    params = uri.query_params
    max = env["JOOBQUI_DB_POOL_SIZE"]?.try(&.to_i?).try { |n| n.clamp(2, 500) } || 20
    idle = env["JOOBQUI_DB_IDLE_POOL_SIZE"]?.try(&.to_i?).try { |n| n.clamp(1, 500) } || Math.min(max, 10)
    wait = env["JOOBQUI_DB_CHECKOUT_TIMEOUT"]?.try(&.to_f?).try { |n| n.clamp(0.1, 300.0) } || 5.0
    initial = database_configured?(env) ? "1" : "0"
    {"max_pool_size" => max.to_s, "max_idle_pool_size" => idle.to_s, "initial_pool_size" => initial, "checkout_timeout" => wait.to_s}.each do |name, value|
      params[name] = value unless params.has_key?(name)
    end
    uri.query = params.to_s
    uri.to_s
  end
end

# Keep the self-hosted pool in db/schema out of control-plane startup.

module JoobQUI::Migrations
  def self.run(connection : DB::Connection | DB::Transaction) : Nil
    CQL::Migrator.new(JOOBQ_DB.bind(connection), CQL::MigratorConfig.new(auto_sync: false, migration_namespace: "JoobQUI::Migrations")).up
  end
end

module JoobQUI
  def self.migrate! : Nil
    return unless database_configured?

    JOOBQ_DB.with_connection { |connection| Migrations.run(connection) }
  end
end

module JoobQUI::ControlPlane::Migrations
  def self.run(db : DB::Database | DB::Connection | DB::Transaction) : Nil
    CQL::Migrator.new(Records::SCHEMA.bind(db), config).up
  end

  def self.config : CQL::MigratorConfig
    CQL::MigratorConfig.new(auto_sync: false, migration_namespace: "JoobQUI::ControlPlane::Migrations")
  end

  def self.ready?(db : DB::Database | DB::Connection | DB::Transaction) : Bool
    CQL::Migrator.ready?(Records::SCHEMA.bind(db), config)
  end
end
