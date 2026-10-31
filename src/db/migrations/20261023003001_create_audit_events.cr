require "cql"

module JoobQUI::Migrations
  class CreateAuditEvents < CQL::Migration(20261023003001_i64)
    def up
      schema.table :audit_events do
        primary :id, Int64
        timestamp :occurred_at
        varchar :actor, size: 255
        varchar :role, size: 20, default: ""
        varchar :client, size: 64
        varchar :action, size: 100
        varchar :target, size: 500
        varchar :detail, size: 255, null: true
        varchar :outcome, size: 20
        varchar :request_id, size: 64
        index [:occurred_at], name: "idx_audit_events_occurred_at"
        index [:actor], name: "idx_audit_events_actor"
        index [:action], name: "idx_audit_events_action"
      end
      schema.audit_events.create!
    end

    def down
      raise CQL::Migrator::Error.new("Historical migration CreateAuditEvents is irreversible; restore a database backup")
    end
  end
end
