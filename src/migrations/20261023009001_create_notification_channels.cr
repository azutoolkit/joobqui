module JoobQUI::Migrations
  # Where alerts are sent (item 9). `url_sealed` and `secret_sealed` hold webhook URLs and keys encrypted by the app.
  class CreateNotificationChannels < CQL::Migration(20261023009001)
    include JoobQUI::DatabaseMigrations::ForwardOnly

    def up
      [
        "CREATE TABLE IF NOT EXISTS notification_channels (" \
        "id BIGSERIAL PRIMARY KEY, " \
        "name VARCHAR(80) NOT NULL, " \
        "kind VARCHAR(20) NOT NULL, " \
        "enabled BOOLEAN NOT NULL DEFAULT TRUE, " \
        "min_severity VARCHAR(20) NOT NULL DEFAULT 'info', " \
        "email VARCHAR(254), " \
        "url_sealed TEXT, " \
        "secret_sealed TEXT, " \
        "created_at TIMESTAMPTZ NOT NULL DEFAULT now(), " \
        "updated_at TIMESTAMPTZ NOT NULL DEFAULT now())",
        "CREATE UNIQUE INDEX IF NOT EXISTS index_notification_channels_on_lower_name ON notification_channels (lower(name))",
      ].each { |sql| schema.exec(sql) }
    end
  end
end
