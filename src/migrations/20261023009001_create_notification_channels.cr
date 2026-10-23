module JoobQUI::Migrations
  # Where alerts are sent (item 9). `url_sealed` and `secret_sealed` hold webhook URLs and keys encrypted by the app.
  register(20261023009001_i64, "create_notification_channels", [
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
  ])
end
