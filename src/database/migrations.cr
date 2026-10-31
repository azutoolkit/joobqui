require "cql"
require "pg"

module JoobQUI::DatabaseMigrations
  # Preserve coordination with already deployed pre-CQL application images.
  LOCK = 7_426_121_001_i64

  # This source borrows the caller's already-budgeted connection. It never opens
  # another pool, releases that connection, or closes its owner's database.
  class BorrowedConnection < CQL::ConnectionSource
    def initialize(@connection : DB::Connection); end

    def using_connection(& : DB::Connection -> _)
      yield @connection
    end

    def pool_stats : CQL::PoolStats
      CQL::PoolStats.new(1, 0, 1, 1)
    end

    def adapter : CQL::Adapter?
      CQL::Adapter::Postgres
    end

    def close : Nil
      # Lifetime belongs to the caller, not this borrowed source.
    end
  end

  module ForwardOnly
    def down
      raise CQL::Migrator::Error.new("Application migrations are forward-only; roll back a compatible image without down-migrating.")
    end
  end

  # CQL has one global discovery registry. Filter its public pending query per
  # application without mutating that registry (concurrent runs stay isolated).
  class ScopedMigrator < CQL::Migrator
    def initialize(schema : CQL::Schema, @selected : Array(CQL::BaseMigration.class))
      super(schema, CQL::MigratorConfig.new(auto_sync: false))
    end

    def pending_migrations : Array(CQL::BaseMigration.class)
      super.select { |migration| @selected.includes?(migration) }
    end

    def print_applied_migrations
      # Terminal tables would corrupt the CLI's structured output. History remains
      # available through CQL's applied_migrations and its normal ledger table.
    end
  end

  def self.catalog(namespace : String) : Array(CQL::BaseMigration.class)
    CQL::Migrator.migrations.select { |migration| migration.name.starts_with?(namespace) }.sort_by(&.version)
  end

  def self.run(connection : DB::Connection, migrations : Array(CQL::BaseMigration.class), prepare : (-> Nil)? = nil) : Nil
    raise CQL::Migrator::Error.new("Nontransactional DDL requires a separate reviewed procedure") unless migrations.all?(&.ddl_transaction?)
    # URI is metadata for this exact database; the borrowed source executes every
    # query. No credentials are recovered from the pool and no URI is opened.
    database, address, port, sockets = connection.query_one("SELECT current_database(),inet_server_addr()::text,inet_server_port(),current_setting('unix_socket_directories')", as: {String, String?, Int32?, String})
    uri = URI.new(scheme: "postgres", host: address, port: port, path: "/#{URI.encode_path_segment(database)}")
    uri.query = URI::Params{"host" => sockets.split(',').first.strip.strip('"')}.to_s unless address
    schema = CQL::Schema.new(:joobqui_migrations, uri.to_s, CQL::Adapter::Postgres, source: BorrowedConnection.new(connection))
    schema.ddl_transaction do
      schema.exec_query do |c|
        c.exec("SELECT pg_advisory_xact_lock($1)", LOCK)
        c.exec("CREATE TABLE IF NOT EXISTS joobqui_migrations (version BIGINT PRIMARY KEY, name TEXT NOT NULL, applied_at TIMESTAMPTZ NOT NULL DEFAULT now())")
      end
      prepare.try(&.call)
      migrator = ScopedMigrator.new(schema, migrations)
      # Import old history only for this profile, without replaying applied DDL
      # or data migrations. The entire bridge and native CQL batch are atomic.
      schema.exec_query do |c|
        migrations.each do |migration|
          c.exec("INSERT INTO cql_schema_migrations(name,version) SELECT $1,version FROM joobqui_migrations WHERE version=$2 ON CONFLICT(version) DO NOTHING", migration.name, migration.version)
        end
      end
      migrator.up
      # Keep rollback to an older compatible image safe. CQL is authoritative;
      # the old ledger is only an import source / compatibility mirror.
      schema.exec_query do |c|
        migrations.each do |migration|
          c.exec("INSERT INTO joobqui_migrations(version,name) SELECT version,name FROM cql_schema_migrations WHERE version=$1 ON CONFLICT(version) DO NOTHING", migration.version)
        end
      end
    end
  end
end
