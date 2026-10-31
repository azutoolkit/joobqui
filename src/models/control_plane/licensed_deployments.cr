require "./persistence"

module JoobQUI::ControlPlane::Records
  struct LicensedDeployment
    include CQL::Model(UUID)
    db_context schema: SCHEMA, table: :licensed_deployments
    getter organization_id : UUID
    getter origin : String
    getter secret_hash : String
    getter disabled_at : Time?
    getter created_at : Time
  end
end
