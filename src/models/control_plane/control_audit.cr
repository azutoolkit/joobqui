require "./persistence"
require "../../db/control_plane_schema"

module JoobQUI::ControlPlane::Records
  struct ControlAudit
    include CQL::Model(Int64)
    db_context schema: SCHEMA, table: :control_audit
    include Persistence
    getter organization_id : UUID
    getter actor : String
    getter action : String
    getter outcome : String
    getter created_at : Time
    getter environment_id : UUID?
    getter job_id : UUID?
  end
end
