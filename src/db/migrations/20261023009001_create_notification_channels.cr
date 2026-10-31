module JoobQUI::Migrations
  class CreateNotificationChannels < CQL::Migration(20261023009001_i64)
    def up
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
      schema.alter :notification_channels do
        change_column :url_sealed, String, sql_type: :text
        change_column :secret_sealed, String, sql_type: :text
        change_column :created_at, Time, sql_type: :timestamptz
        change_column :updated_at, Time, sql_type: :timestamptz
      end
      schema.exec("CREATE UNIQUE INDEX index_notification_channels_on_lower_name ON notification_channels (lower(name))")
    end

    def down
      schema.notification_channels.drop!
    end
  end
end
