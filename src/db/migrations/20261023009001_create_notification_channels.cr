require "../migration_helpers"

module JoobQUI::Migrations
  class CreateNotificationChannels < CQL::Migration(20261023009001_i64)
    def up
      fresh = !Database.table_exists?(schema, "notification_channels")
      schema.table :notification_channels do
        primary :id, Int64
        varchar :name, size: 80
        varchar :kind, size: 20
        boolean :enabled, default: true
        varchar :min_severity, size: 20, default: "info"
        varchar :email, size: 254, null: true
        text :url_sealed, null: true
        text :secret_sealed, null: true
        timestamps
      end
      schema.notification_channels.create!
      if fresh
        Database.postgres_types(schema, :notification_channels,
          text: [:url_sealed, :secret_sealed], timestamptz: [:created_at, :updated_at])
      end
      schema.exec("CREATE UNIQUE INDEX IF NOT EXISTS index_notification_channels_on_lower_name ON notification_channels (lower(name))")
    end

    def down
      raise CQL::Migrator::Error.new("Historical migration CreateNotificationChannels is irreversible; restore a database backup")
    end
  end
end
