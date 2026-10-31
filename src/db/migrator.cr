require "./connection_sources"

module JoobQUI::Database
  LEGACY_LOCK = 7_426_121_001_i64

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

  def self.bind(mapping : CQL::Schema, connection : DB::Connection) : CQL::Schema
    schema = CQL::Schema.new(mapping.name, mapping.uri, CQL::Adapter::Postgres, source: BorrowedConnection.new(connection))
    schema.tables.merge!(mapping.tables)
    schema
  end

  # Import shipped versions into CQL's ledger without replaying their data
  # backfills. Keep the old ledger in sync for compatibility with older binaries.
  # The legacy lock coordinates upgrades with those binaries; CQL also takes its
  # own migration lock. DDL, history import and history writes commit together.
  def self.migrate(schema : CQL::Schema, namespace : String, schema_path : String, schema_name : Symbol, prepare : (-> Nil)? = nil) : Nil
    config = CQL::MigratorConfig.new(
      schema_file_path: schema_path,
      schema_name: schema_name,
      schema_symbol: schema.name,
      auto_sync: false)
    schema.transaction do
      schema.with_connection { |db| db.exec("SELECT pg_advisory_xact_lock($1)", LEGACY_LOCK) }
      prepare.try(&.call)
      schema.exec("CREATE TABLE IF NOT EXISTS joobqui_migrations (version BIGINT PRIMARY KEY, name TEXT NOT NULL, applied_at TIMESTAMPTZ NOT NULL DEFAULT now())")
      migrator = Migrator.new(schema, config, namespace)
      # Each profile has an irreversible historical baseline. Once imported,
      # CQL is authoritative: do not resurrect a later rolled-back migration.
      unless migrator.applied_migrations.any? { |migration| migration.name.starts_with?(namespace) }
        schema.with_connection do |db|
          CQL::Migrator.migrations.select { |migration| migration.name.starts_with?(namespace) }.each do |migration|
            db.exec(<<-SQL, migration.name, migration.version)
              INSERT INTO cql_schema_migrations (name, version)
              SELECT $1, version FROM joobqui_migrations WHERE version = $2
              ON CONFLICT (version) DO NOTHING
              SQL
          end
        end
      end
      migrator.up
      schema.exec(<<-SQL)
        INSERT INTO joobqui_migrations (name, version)
        SELECT name, version FROM cql_schema_migrations
        ON CONFLICT (version) DO NOTHING
        SQL
    end
  end
end
