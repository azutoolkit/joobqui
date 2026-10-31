require "./migrator"
require "./control_plane_schema"
require "./migrations/control_plane/*"

module JoobQUI::ControlPlane::Migrations
  VERSION = 20261031000007_i64
  LOCK    = Database::LEGACY_LOCK

  def self.run(db : DB::Database) : Nil
    db.using_connection do |connection|
      schema = Database.bind(Records::SCHEMA, connection)
      Database.migrate(schema, "JoobQUI::ControlPlane::Migrations::", "src/db/control_plane_schema.cr", :SCHEMA)
    end
  end

  def self.ready?(db : DB::Database) : Bool
    db.query_one?("SELECT version FROM cql_schema_migrations WHERE version=$1", VERSION, as: Int64) == VERSION
  rescue DB::Error
    false
  end
end
