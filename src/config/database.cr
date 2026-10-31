require "cql"
require "uuid"

# CQL 1.0.2 supports UUID model fields but omits UUID from its DDL type map.
# Keep UUID declarations native in schemas/migrations without changing the shard.
enum CQL::Adapter
  def sql_type(type : UUID.class) : String
    return "UUID" if postgres_compatible?
    raise CQL::Error.new("JoobQUI UUID migrations require PostgreSQL")
  end
end

module JoobQUI
  # crystal-db's pool defaults are unbounded (any number of connections) with one idle, which a burst turns into a
  # connection storm and then into a pile of reconnects. `DATABASE_URL` is given these limits unless its query string
  # already sets them; `JOOBQUI_DB_POOL_SIZE`, `JOOBQUI_DB_IDLE_POOL_SIZE` and `JOOBQUI_DB_CHECKOUT_TIMEOUT` (seconds) change the
  # defaults. A value in the URL wins.
  def self.database_url(env = ENV) : String
    url = env["DATABASE_URL"]
    uri = URI.parse(url)
    params = uri.query_params
    max = env["JOOBQUI_DB_POOL_SIZE"]?.try(&.to_i?).try { |n| n.clamp(2, 500) } || 20
    idle = env["JOOBQUI_DB_IDLE_POOL_SIZE"]?.try(&.to_i?).try { |n| n.clamp(1, 500) } || Math.min(max, 10)
    wait = env["JOOBQUI_DB_CHECKOUT_TIMEOUT"]?.try(&.to_f?).try { |n| n.clamp(0.1, 300.0) } || 5.0
    {"max_pool_size" => max.to_s, "max_idle_pool_size" => idle.to_s, "initial_pool_size" => "1", "checkout_timeout" => wait.to_s}.each do |name, value|
      params[name] = value unless params.has_key?(name)
    end
    uri.query = params.to_s
    uri.to_s
  end
end

module JoobQUI::Database
  # Models borrow the caller's pool or transaction. No model opens another pool,
  # changes a global db_context, or releases a connection owned by a transaction.
  class UnboundSource < CQL::ConnectionSource
    def using_connection(& : DB::Connection -> _)
      raise CQL::Error.new("Use Record.on(db), Record.insert(db), Record.update(db), or Record.delete(db)")
    end

    def pool_stats : CQL::PoolStats
      CQL::PoolStats.new(0, 0, 0, 0)
    end

    def close : Nil
    end
  end

  class BorrowedConnection < UnboundSource
    def initialize(@connection : DB::Connection); end

    def using_connection(& : DB::Connection -> _)
      yield @connection
    end
  end

  # CQL 1.0.2 maps String (including `text`) to VARCHAR and Time to TIMESTAMP.
  # Use PostgreSQL TEXT/TIMESTAMPTZ where the current DSL cannot declare them.
  def self.postgres_types(schema : CQL::Schema, table : Symbol, text : Array(Symbol) = [] of Symbol, timestamptz : Array(Symbol) = [] of Symbol) : Nil
    changes = text.map { |column| "ALTER COLUMN #{column} TYPE TEXT" }
    changes.concat(timestamptz.map { |column| "ALTER COLUMN #{column} TYPE TIMESTAMPTZ" })
    schema.exec("ALTER TABLE #{table} #{changes.join(", ")}") unless changes.empty?
  end

  # CQL registers classes globally. Both applications can be loaded in one
  # process (the spec suite), but must only run their own migrations.
  class Migrator < CQL::Migrator
    def initialize(schema : CQL::Schema, config : CQL::MigratorConfig, @namespace : String)
      super(schema, config)
    end

    private def sorted_migrations
      super.select { |migration| migration.name.starts_with?(@namespace) }
    end
  end

  def self.bind(mapping : CQL::Schema, db : DB::Database | DB::Connection) : CQL::Schema
    source = db.is_a?(DB::Database) ? CQL::DatabaseSource.new(db) : BorrowedConnection.new(db)
    schema = CQL::Schema.new(mapping.name, mapping.uri, mapping.adapter, source: source)
    schema.tables.merge!(mapping.tables)
    schema
  end

  # CQL owns the ledger, advisory lock and DDL transaction. Only profile selection
  # is application-specific; auto_sync is off because mappings are maintained here.
  def self.migrator(schema : CQL::Schema, namespace : String) : Migrator
    # CQL alters its table declarations. Keep migration/rollback changes local,
    # and make Table#create!/drop! use the caller's connection source.
    schema.tables.transform_values! do |table|
      copy = CQL::Table.new(table.table_name, schema, table.as_name)
      table.columns.each { |name, column| copy.columns[name] = column.dup.tap(&.table=(copy)) }
      table.foreign_keys.each do |key|
        copy.foreign_key(key.columns, references: key.references_table, references_columns: key.references_columns,
          name: key.name, on_delete: key.on_delete, on_update: key.on_update)
      end
      copy.unique_constraints.concat(table.unique_constraints)
      copy.check_constraints.concat(table.check_constraints)
      table.indexes.each { |index| copy.index(index.columns, unique: index.unique?, name: index.name) }
      copy
    end
    Migrator.new(schema, CQL::MigratorConfig.new(auto_sync: false), namespace)
  end
end

# Keep the self-hosted pool in db/schema out of control-plane startup.
require "../db/control_plane_schema"
require "../db/migrations/*"
require "../db/migrations/control_plane/*"

module JoobQUI::Migrations
  def self.run(connection : DB::Connection) : Nil
    Database.migrator(Database.bind(JOOBQ_DB, connection), "JoobQUI::Migrations::").up
  end
end

module JoobQUI
  def self.migrate! : Nil
    JOOBQ_DB.with_connection { |connection| Migrations.run(connection) }
  end
end

module JoobQUI::ControlPlane::Migrations
  def self.run(db : DB::Database | DB::Connection) : Nil
    Database.migrator(Database.bind(Records::SCHEMA, db), "JoobQUI::ControlPlane::Migrations::").up
  end

  # Health checks must not create the ledger or acquire a migration lock, as
  # constructing CQL::Migrator does. Require every registered profile version.
  def self.ready?(db : DB::Database | DB::Connection) : Bool
    applied = db.query_all("SELECT version FROM cql_schema_migrations", as: Int64).to_set
    CQL::Migrator.migrations.select { |migration| migration.name.starts_with?("JoobQUI::ControlPlane::Migrations::") }
      .all? { |migration| applied.includes?(migration.version) }
  rescue DB::Error | CQL::Postgres::Error
    false
  end
end
