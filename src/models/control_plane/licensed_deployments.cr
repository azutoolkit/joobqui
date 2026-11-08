module JoobQUI::ControlPlane::Records
  struct LicensedDeployment
    include CQL::Model(UUID)
    db_context schema: SCHEMA, table: :licensed_deployments
    getter organization_id : UUID
    getter origin : String
    getter auth_protocol : String?
    getter secret_hash : String
    getter disabled_at : Time?
    getter created_at : Time
    getter name : String
    getter last_heartbeat_at : Time?
    getter reported_users : Int32
    getter reported_version : String?
    getter installation_key : String?
    getter anomaly_flags : String?
    getter anomaly_seen_at : Time?

    def disabled? : Bool
      !@disabled_at.nil?
    end
  end
end
