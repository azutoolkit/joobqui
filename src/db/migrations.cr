require "./schema"
require "./migrator"
require "./migrations/*"

module JoobQUI::Migrations
  LOCK = Database::LEGACY_LOCK

  def self.run(connection : DB::Connection, prepare : (-> Nil)? = nil) : Nil
    schema = Database.bind(JOOBQ_DB, connection)
    Database.migrate(schema, "JoobQUI::Migrations::", "src/db/schema.cr", :JOOBQ_DB, prepare)
  end
end

module JoobQUI
  def self.migrate! : Nil
    JOOBQ_DB.with_connection { |connection| Migrations.run(connection) }
  end
end
