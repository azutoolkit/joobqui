require "./database/migrations"

module JoobQUI
  module Migrations
    LOCK = DatabaseMigrations::LOCK

    def self.run(connection : DB::Connection, prepare : (-> Nil)? = nil) : Nil
      DatabaseMigrations.run(connection, DatabaseMigrations.catalog("JoobQUI::Migrations::"), prepare)
    end
  end

  def self.migrate! : Nil
    JOOBQ_DB.exec_query { |connection| Migrations.run(connection) }
  end
end
