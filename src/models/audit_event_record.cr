require "./persistence/atomic_writes"

module JoobQUI
  struct AuditEventRecord
    include CQL::ActiveRecord::Model(Int64)
    include AtomicWrites
    db_context schema: JOOBQ_DB, table: :audit_events

    getter occurred_at : Time
    getter actor : String
    getter role : String
    getter client : String
    getter action : String
    getter target : String
    getter detail : String?
    getter outcome : String
    getter request_id : String

    def to_api : Api::AuditEvent
      Api::AuditEvent.new(id!, occurred_at.to_unix_ms, actor, role, client, action, target, detail, outcome, request_id)
    end
  end
end
