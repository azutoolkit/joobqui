require "./persistence"

module JoobQUI::ControlPlane::Records
  struct Organization
    include CQL::Model(UUID)
    db_context schema: SCHEMA, table: :organizations
    getter slug : String
    getter name : String
    getter created_at : Time
    getter settings_revision : Int64
  end
end
