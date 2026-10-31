module JoobQUI::Migrations
  # The audit log. `config/database.cr` creates the table on a new install; this covers a database made before it.
  class CreateAuditEvents < CQL::Migration(20261023003001)
    include JoobQUI::DatabaseMigrations::ForwardOnly

    def up
      [
        "CREATE TABLE IF NOT EXISTS audit_events (id BIGSERIAL PRIMARY KEY, occurred_at TIMESTAMP NOT NULL, actor VARCHAR(255) NOT NULL, " \
        "role VARCHAR(20) NOT NULL DEFAULT '', client VARCHAR(64) NOT NULL, action VARCHAR(100) NOT NULL, target VARCHAR(500) NOT NULL, " \
        "detail VARCHAR(255), outcome VARCHAR(20) NOT NULL, request_id VARCHAR(64) NOT NULL)",
        "CREATE INDEX IF NOT EXISTS idx_audit_events_occurred_at ON audit_events (occurred_at)",
        "CREATE INDEX IF NOT EXISTS idx_audit_events_actor ON audit_events (actor)",
        "CREATE INDEX IF NOT EXISTS idx_audit_events_action ON audit_events (action)",
      ].each { |sql| schema.exec(sql) }
    end
  end
end
