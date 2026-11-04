module JoobQUI::ControlPlane::Records
  struct PlatformOrganization
    include JSON::Serializable

    getter id : UUID
    getter name : String
    getter slug : String
    getter tier : String
    getter state : String
    getter max_users : Int32
    getter max_deployments : Int32
    getter sso_allowed : Bool
    getter manual_override : Bool
    getter paid_until : Time?
    getter deployments_count : Int32
    getter created_at : Time

    def initialize(
      @id : UUID,
      @name : String,
      @slug : String,
      @tier : String,
      @state : String,
      @max_users : Int32,
      @max_deployments : Int32,
      @sso_allowed : Bool,
      @manual_override : Bool,
      @paid_until : Time?,
      @deployments_count : Int32,
      @created_at : Time,
    )
    end
  end

  struct PlatformDeployment
    include JSON::Serializable

    getter id : UUID
    getter organization_id : UUID
    getter organization_name : String
    getter name : String
    getter origin : String
    getter reported_version : String?
    getter reported_users : Int32
    getter last_heartbeat_at : Time?
    getter disabled : Bool
    getter created_at : Time

    def initialize(
      @id : UUID,
      @organization_id : UUID,
      @organization_name : String,
      @name : String,
      @origin : String,
      @reported_version : String?,
      @reported_users : Int32,
      @last_heartbeat_at : Time?,
      @disabled : Bool,
      @created_at : Time,
    )
    end
  end
end
