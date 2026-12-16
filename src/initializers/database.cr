require "./database_url"

module JoobQUI::Migrations
  def self.run(connection : DB::Connection | DB::Transaction) : Nil
    CQL::Migrator.new(JOOBQ_DB.bind(connection), config).up
  end

  def self.config : CQL::MigratorConfig
    CQL::MigratorConfig.new(auto_sync: false, migration_namespace: "JoobQUI::Migrations")
  end

  def self.ready?(db : DB::Database | DB::Connection | DB::Transaction) : Bool
    CQL::Migrator.ready?(JOOBQ_DB.bind(db), config)
  end
end

module JoobQUI
  def self.migrate! : Nil
    return unless database_configured?

    JOOBQ_DB.with_connection { |connection| Migrations.run(connection) }
  end
end
