require "./persistence"
require "../../db/control_plane_schema"

module JoobQUI::ControlPlane::Records
  struct ControlAlertRule
    include CQL::Model(UUID)
    db_context schema: SCHEMA, table: :control_alert_rules
    include Persistence
    @[DB::Field(key: "id", converter: JoobQUI::ControlPlane::Records::UUIDStorage)]
    @_id_storage : String? = nil
    getter organization_id : UUID
    getter environment_id : UUID
    getter definition : JSON::Any
    getter revision : Int64
    getter observation : JSON::Any
    getter observed_at : Time?
  end
end
