require "cql"

module JoobQUI
  # Changes to tables that already exist. The accounts schema only creates what is missing, so a new column on an
  # existing table goes in a migration; the table definition in `config/database.cr` gets the same column for new
  # installs. A migration is a file in `src/migrations/` named `<YYYYMMDDNNNNNN>_<what>.cr` that calls `register`
  # with its version and SQL. All pending ones run in one transaction under an advisory lock, so two instances that
  # start together cannot both run them and a half-applied migration is rolled back.
  module Migrations
    LOCK = 7_426_121_001_i64

    record Migration, version : Int64, name : String, statements : Array(String)

    class_getter all = [] of Migration

    def self.register(version : Int64, name : String, statements : Array(String)) : Nil
      raise ArgumentError.new("migration #{version} is registered twice") if all.any? { |known| known.version == version }

      all << Migration.new(version, name, statements)
    end

    # Runs the ones not yet recorded, in version order. The lock is taken first, and `prepare` (creating the tables that are
    # missing) and the record table come after it, so two instances starting together cannot race on either.
    def self.run(db : DB::Connection, prepare : (-> Nil)? = nil) : Nil
      db.transaction do |tx|
        connection = tx.connection
        connection.exec("SELECT pg_advisory_xact_lock($1)", LOCK)
        prepare.try(&.call)
        connection.exec("CREATE TABLE IF NOT EXISTS joobqui_migrations (version BIGINT PRIMARY KEY, name TEXT NOT NULL, applied_at TIMESTAMPTZ NOT NULL DEFAULT now())")
        all.sort_by(&.version).each do |migration|
          next if connection.scalar("SELECT COUNT(*) FROM joobqui_migrations WHERE version = $1", migration.version).as(Int64) > 0

          migration.statements.each { |sql| connection.exec(sql) }
          connection.exec("INSERT INTO joobqui_migrations (version, name) VALUES ($1, $2)", migration.version, migration.name)
        end
      end
    end
  end

  # Brings the database up to date: under the migrations lock, creates the tables that are missing, then applies the migrations not
  # yet recorded.
  def self.migrate! : Nil
    JOOBQ_DB.with_connection { |connection| Migrations.run(connection, -> { JOOBQ_DB.tables[:accounts].create! }) }
  end
end
