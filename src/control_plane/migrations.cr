require "../database/migrations"
require "./tenancy"
require "./migrations/*"

module JoobQUI::ControlPlane
  module Migrations
    VERSION = 20261031000007_i64
    LOCK    = JoobQUI::DatabaseMigrations::LOCK

    def self.catalog : Array(CQL::BaseMigration.class)
      JoobQUI::DatabaseMigrations.catalog("JoobQUI::ControlPlane::Migrations::")
    end

    def self.run(db : DB::Database) : Nil
      db.using_connection { |connection| JoobQUI::DatabaseMigrations.run(connection, catalog) }
    end

    def self.ready?(db : DB::Database) : Bool
      required = catalog
      return false if required.empty?
      applied = db.query_all("SELECT version FROM cql_schema_migrations", as: Int64)
      required.all? { |migration| applied.includes?(migration.version) }
    rescue DB::Error
      false
    end
  end

  class PostgresReadiness < JoobQPro::Tenancy::Readiness
    def initialize(@db : DB::Database); end

    def ready? : Bool
      Migrations.ready?(@db)
    end
  end
end
