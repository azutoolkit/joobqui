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
    # Per-customer Pro key lifetime in days; null ⇒ uses the platform default (JOOBQUI_PRO_KEY_TTL_DAYS).
    getter pro_key_ttl_days : Int32?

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
      @pro_key_ttl_days : Int32? = nil,
    )
    end
  end

  # One Pro usage report row for the platform admin, with anomaly flags computed on read (advisory only, never
  # auto-blocking). See `Licensing::Ledger#pro_usage_reports`.
  struct ProUsageReport
    include JSON::Serializable

    getter organization_id : UUID
    getter organization : String
    getter deployment_id : UUID
    getter deployment_name : String
    getter instance_id : String
    getter worker_count : Int32
    getter features : Array(String)
    getter pro_active : Bool
    getter reported_at : Time
    # Licensed deployment count (`servers`) for the organization.
    getter servers : Int32
    # Distinct instances seen for this deployment.
    getter instance_count : Int32
    # Advisory anomaly flags, e.g. `instances_exceed_servers`, `multiple_networks`, `pro_without_entitlement`.
    getter flags : Array(String)

    def initialize(
      @organization_id : UUID,
      @organization : String,
      @deployment_id : UUID,
      @deployment_name : String,
      @instance_id : String,
      @worker_count : Int32,
      @features : Array(String),
      @pro_active : Bool,
      @reported_at : Time,
      @servers : Int32,
      @instance_count : Int32,
      @flags : Array(String),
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
    # Whether the platform admin has revoked this deployment's Pro entitlement (takes effect at the next renewal).
    getter pro_revoked : Bool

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
      @pro_revoked : Bool = false,
    )
    end
  end
end
