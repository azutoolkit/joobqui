require "./database_url"

# Keep the self-hosted pool in db/schema out of control-plane startup.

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
