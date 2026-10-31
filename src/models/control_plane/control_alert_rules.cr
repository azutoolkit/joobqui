require "./persistence"

module JoobQUI::ControlPlane::Records
  struct ControlAlertRule
    include CQL::Model(UUID)
    db_context schema: SCHEMA, table: :control_alert_rules
    getter organization_id : UUID
    getter environment_id : UUID
    getter definition : JSON::Any
    getter revision : Int64
    getter observation : JSON::Any
    getter observed_at : Time?
  end
end
