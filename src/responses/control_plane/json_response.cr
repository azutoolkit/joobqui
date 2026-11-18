module JoobQUI::ControlPlane
  module Views
    struct EmptyObject
      include JSON::Serializable

      def initialize
      end
    end

    struct Ok
      include JSON::Serializable

      getter ok : Bool = true

      def initialize(@ok : Bool = true)
      end
    end

    struct HealthStatus
      include JSON::Serializable

      getter status : String

      def initialize(@status : String)
      end
    end

    struct CapabilitiesSso
      include JSON::Serializable

      getter enabled : Bool
      getter name : String
      getter only : Bool

      def initialize(@enabled : Bool, @name : String = "Single sign-on", @only : Bool = false)
      end
    end

    struct Capabilities
      include JSON::Serializable

      getter sign_up : String
      getter sso : CapabilitiesSso
      getter recovery : Bool
      getter mfa : Bool
      getter access_credential_login : Bool

      def initialize(
        @sign_up : String,
        @sso : CapabilitiesSso,
        @recovery : Bool,
        @mfa : Bool,
        @access_credential_login : Bool,
      )
      end
    end

    struct ClientItem
      include JSON::Serializable

      getter id : UUID
      getter name : String
      getter account_id : Int64?
      getter environment_id : UUID?
      getter scopes : String
      getter revision : Int64
      getter revoked_at : Time?

      def initialize(
        @id : UUID,
        @name : String,
        @account_id : Int64?,
        @environment_id : UUID?,
        @scopes : String,
        @revision : Int64,
        @revoked_at : Time?,
      )
      end
    end

    struct ClientList
      include JSON::Serializable

      getter clients : Array(ClientItem)

      def initialize(@clients : Array(ClientItem))
      end
    end

    struct ClientCreated
      include JSON::Serializable

      getter client_id : UUID
      getter client_secret : String
      getter scopes : String
      getter token_url : String

      def initialize(
        @client_id : UUID,
        @client_secret : String,
        @scopes : String,
        @token_url : String,
      )
      end
    end

    struct ClientRotated
      include JSON::Serializable

      getter client_id : UUID
      getter client_secret : String

      def initialize(@client_id : UUID, @client_secret : String)
      end
    end

    struct LicensingDeploymentSummary
      include JSON::Serializable

      getter id : UUID
      getter origin : String
      getter disabled : Bool
      getter name : String
      getter last_heartbeat_at : Time?
      getter reported_users : Int32
      getter reported_version : String?
      # Copy signals seen in the last day (`instance_limit_exceeded`, `multiple_networks`); empty when none.
      getter anomaly_flags : Array(String)
      # The server registered an installation key: its check-ins are signed.
      getter signed_checkins : Bool

      def initialize(
        @id : UUID,
        @origin : String,
        @disabled : Bool,
        @name : String = "",
        @last_heartbeat_at : Time? = nil,
        @reported_users : Int32 = 0,
        @reported_version : String? = nil,
        @anomaly_flags : Array(String) = [] of String,
        @signed_checkins : Bool = false,
      )
      end
    end

    struct LicensingStatus
      include JSON::Serializable

      getter eligible : Bool
      getter status : String
      getter deployments : Array(LicensingDeploymentSummary)
      getter tier : String
      getter max_users : Int32
      getter max_deployments : Int32
      getter sso_allowed : Bool
      getter manual_override : Bool
      getter paid_until : Time?
      # The tiers sold through Stripe Checkout (those with a price); others are contact-sales. Empty without Stripe.
      getter self_serve_tiers : Array(String)
      # The plans behind them, by Stripe lookup key (`pro_monthly`, ...): the billing periods the console offers.
      getter self_serve_plans : Array(String)
      # Whether a Stripe customer is recorded, so the billing portal can be opened.
      getter billing_portal : Bool
      # Per-customer Pro key lifetime in days (null ⇒ platform default). Platform-admin only to change.
      getter pro_key_ttl_days : Int32?
      # The Pro entitlement the next renewal would issue: "paid", "trial" or "none".
      getter pro_key_type : String
      # Preview of the Pro key's expiry (never stored; recomputed each renewal). Null when Pro is off.
      getter pro_key_expires_at : Time?
      # The soft limit of instances per licence (0 = unlimited): above it the server is flagged, not refused.
      getter max_instances : Int32
      # False before launch (`JOOBQUI_CHECKOUT_MODE=closed`): no plan can be bought yet; the trial can be started.
      getter checkout_open : Bool

      def initialize(
        @eligible : Bool,
        @status : String,
        @deployments : Array(LicensingDeploymentSummary),
        @tier : String = "pro",
        @max_users : Int32 = 0,
        @max_deployments : Int32 = 1,
        @sso_allowed : Bool = false,
        @manual_override : Bool = false,
        @paid_until : Time? = nil,
        @self_serve_tiers : Array(String) = [] of String,
        @self_serve_plans : Array(String) = [] of String,
        @billing_portal : Bool = false,
        @pro_key_ttl_days : Int32? = nil,
        @pro_key_type : String = "none",
        @pro_key_expires_at : Time? = nil,
        @max_instances : Int32 = 0,
        @checkout_open : Bool = true,
      )
      end
    end

    # The answer to a portal sign-up: the account exists and its verification link was mailed; no session yet.
    struct SignUpAccepted
      include JSON::Serializable

      getter verification : String

      def initialize(@verification : String = "sent")
      end
    end

    struct LicensingUrl
      include JSON::Serializable

      getter url : String

      def initialize(@url : String)
      end
    end

    # A freshly minted trial Pro key, shown once for the operator to set as JOOBQ_PRO_LICENSE.
    struct LicensingProToken
      include JSON::Serializable

      getter token : String
      getter type : String
      getter tier : String
      getter expires_at : Time

      def initialize(@token : String, @type : String, @tier : String, @expires_at : Time)
      end
    end

    struct LicensingRegistered
      include JSON::Serializable

      getter deployment_id : UUID
      getter organization_id : UUID
      getter client_secret : String
      getter callback_uri : String
      getter license_key : String?

      def initialize(
        @deployment_id : UUID,
        @organization_id : UUID,
        @client_secret : String,
        @callback_uri : String,
        @license_key : String? = nil,
      )
      end
    end

    struct LicensingHeartbeat
      include JSON::Serializable

      getter eligible : Bool
      getter status : String
      getter tier : String
      getter max_users : Int32
      getter max_deployments : Int32
      getter sso_allowed : Bool
      getter paid_until : Time?
      getter organization_id : UUID?
      getter deployment_id : UUID?
      getter license_key : String?
      getter pro_license_key : String?

      def initialize(entitlement : JoobQUI::Licensing::Entitlement)
        @eligible = entitlement.eligible
        @status = entitlement.status
        @tier = entitlement.tier
        @max_users = entitlement.max_users
        @max_deployments = entitlement.max_deployments
        @sso_allowed = entitlement.sso_allowed
        @paid_until = entitlement.paid_until
        @organization_id = entitlement.organization_id
        @deployment_id = entitlement.deployment_id
        @license_key = entitlement.license_key
        @pro_license_key = entitlement.pro_license_key
      end
    end

    struct LicensingAuthorization
      include JSON::Serializable

      getter deployment_id : UUID
      getter origin : String
      getter callback_uri : String
      getter eligible : Bool

      def initialize(
        @deployment_id : UUID,
        @origin : String,
        @callback_uri : String,
        @eligible : Bool,
      )
      end
    end

    # What a server gets back when it asks to be connected (RFC 8628 §3.2).
    struct LicensingDeviceAuthorization
      include JSON::Serializable

      getter device_code : String
      getter user_code : String
      getter verification_uri : String
      getter verification_uri_complete : String
      getter expires_in : Int32
      getter interval : Int32

      def initialize(@device_code : String, @user_code : String, @verification_uri : String, @verification_uri_complete : String, @expires_in : Int32, @interval : Int32)
      end
    end

    # The licence a server collects once (device code or enrollment token), and the organization it joined.
    struct LicensingConnected
      include JSON::Serializable

      getter license_key : String
      getter organization_name : String

      def initialize(@license_key : String, @organization_name : String)
      end
    end

    # What the approval page shows about a pending connect request.
    struct LicensingDeviceRequest
      include JSON::Serializable

      getter user_code : String
      getter origin : String
      getter name : String
      getter software_version : String
      getter client_ip : String?
      getter expires_at : Time
      # This organization already has an active server at this address: approving replaces its credentials.
      getter reconnect : Bool
      getter reconnect_name : String?
      getter eligible : Bool
      # The platform disabled this organization's server at this address: it cannot be connected again.
      getter disabled : Bool

      def initialize(@user_code : String, @origin : String, @name : String, @software_version : String, @client_ip : String?,
                     @expires_at : Time, @reconnect : Bool, @reconnect_name : String?, @eligible : Bool, @disabled : Bool)
      end
    end

    struct LicensingEnrollmentTokenSummary
      include JSON::Serializable

      getter id : UUID
      getter name : String
      # The token's first characters, to recognise it (`jq_enroll_ab12…`); never the token.
      getter hint : String
      getter allowed_origin : String?
      getter max_uses : Int32
      getter uses : Int32
      getter expires_at : Time
      getter revoked : Bool
      getter active : Bool
      getter created_at : Time
      getter last_used_at : Time?

      def initialize(@id : UUID, @name : String, @hint : String, @allowed_origin : String?, @max_uses : Int32, @uses : Int32,
                     @expires_at : Time, @revoked : Bool, @active : Bool, @created_at : Time, @last_used_at : Time?)
      end
    end

    struct LicensingEnrollmentTokens
      include JSON::Serializable

      getter tokens : Array(LicensingEnrollmentTokenSummary)

      def initialize(@tokens : Array(LicensingEnrollmentTokenSummary))
      end
    end

    # A new enrollment token: the token itself is in this answer only.
    struct LicensingEnrollmentTokenCreated
      include JSON::Serializable

      getter token : String
      getter enrollment_token : LicensingEnrollmentTokenSummary

      def initialize(@token : String, @enrollment_token : LicensingEnrollmentTokenSummary)
      end
    end

    struct LicensingRedirect
      include JSON::Serializable

      getter redirect_uri : String

      def initialize(@redirect_uri : String)
      end
    end

    struct OrganizationAccessItem
      include JSON::Serializable

      getter id : UUID
      getter slug : String
      getter name : String
      getter role : String

      def initialize(@id : UUID, @slug : String, @name : String, @role : String)
      end
    end

    struct OrganizationList
      include JSON::Serializable

      getter organizations : Array(OrganizationAccessItem)
      getter organization_id : UUID
      getter account_id : Int64
      getter role : String
      getter environment_id : UUID?
      getter organization_locked : Bool
      getter mfa_enrolling : Bool
      getter platform_admin : Bool

      def initialize(
        @organizations : Array(OrganizationAccessItem),
        @organization_id : UUID,
        @account_id : Int64,
        @role : String,
        @environment_id : UUID?,
        @organization_locked : Bool,
        @mfa_enrolling : Bool,
        @platform_admin : Bool = false,
      )
      end
    end

    struct EnvironmentObservation
      include JSON::Serializable

      getter level : String?
      getter observed_at : Time?
      getter connected : Bool?
      getter used_memory_bytes : Int64?
      getter maxmemory_bytes : Int64?
      getter maxmemory_policy : String?
      getter reasons : Array(String)?

      def initialize(
        @level : String? = nil,
        @observed_at : Time? = nil,
        @connected : Bool? = nil,
        @used_memory_bytes : Int64? = nil,
        @maxmemory_bytes : Int64? = nil,
        @maxmemory_policy : String? = nil,
        @reasons : Array(String)? = nil,
      )
      end
    end

    struct EnvironmentSummary
      include JSON::Serializable

      getter id : UUID
      getter organization_id : UUID
      getter slug : String
      getter name : String
      getter status : String
      getter credential_revision : Int64
      getter observation : EnvironmentObservation

      def initialize(
        @id : UUID,
        @organization_id : UUID,
        @slug : String,
        @name : String,
        @status : String,
        @credential_revision : Int64,
        @observation : EnvironmentObservation,
      )
      end
    end

    struct EnvironmentPage
      include JSON::Serializable

      getter environments : Array(EnvironmentSummary)
      getter next_offset : Int32?

      def initialize(@environments : Array(EnvironmentSummary), @next_offset : Int32? = nil)
      end
    end

    struct FleetCounters
      include JSON::Serializable

      getter processed_total : Int64
      getter completed_total : Int64
      getter retries_total : Int64
      getter delayed : Int64
      getter dead : Int64

      def initialize(
        @processed_total : Int64,
        @completed_total : Int64,
        @retries_total : Int64,
        @delayed : Int64,
        @dead : Int64,
      )
      end
    end

    struct FleetEnvironmentSample
      include JSON::Serializable

      getter environment : EnvironmentSummary
      getter observed_at : Time
      getter counters : FleetCounters?
      getter error : String?

      def initialize(
        @environment : EnvironmentSummary,
        @observed_at : Time,
        @counters : FleetCounters? = nil,
        @error : String? = nil,
      )
      end
    end

    struct FleetSummary
      include JSON::Serializable

      getter observed_at : Time
      getter environments : Array(FleetEnvironmentSample)
      getter partial_failure : Bool

      def initialize(
        @observed_at : Time,
        @environments : Array(FleetEnvironmentSample),
        @partial_failure : Bool,
      )
      end
    end

    struct JobEnqueued
      include JSON::Serializable

      getter job_id : String

      def initialize(@job_id : String)
      end
    end

    struct ProbeReport
      include JSON::Serializable

      getter level : String
      getter reasons : Array(String)
      getter observed_at : Time
      getter connected : Bool = true
      getter used_memory_bytes : Int64?
      getter maxmemory_bytes : Int64?
      getter maxmemory_policy : String?

      def initialize(
        @level : String,
        @reasons : Array(String),
        @observed_at : Time = Time.utc,
        @connected : Bool = true,
        @used_memory_bytes : Int64? = nil,
        @maxmemory_bytes : Int64? = nil,
        @maxmemory_policy : String? = nil,
      )
      end
    end

    struct EnvironmentProbeResult
      include JSON::Serializable

      getter report : ProbeReport

      def initialize(@report : ProbeReport)
      end
    end

    struct EnvironmentOnboarded
      include JSON::Serializable

      getter environment_id : UUID
      getter slug : String
      getter name : String
      getter credential_revision : Int64
      getter status : String
      getter report : ProbeReport

      def initialize(
        @environment_id : UUID,
        @slug : String,
        @name : String,
        @credential_revision : Int64,
        @status : String,
        @report : ProbeReport,
      )
      end
    end

    struct MemberItem
      include JSON::Serializable

      getter id : String
      getter email : String
      getter name : String
      getter role : String
      getter role_locked : Bool
      getter active : Bool

      def initialize(
        @id : String,
        @email : String,
        @name : String,
        @role : String,
        @role_locked : Bool,
        @active : Bool,
      )
      end
    end

    struct MemberPage
      include JSON::Serializable

      getter items : Array(MemberItem)
      getter next_offset : Int32?
      getter observed_at : Time

      def initialize(@items : Array(MemberItem), @next_offset : Int32?, @observed_at : Time)
      end
    end

    struct AuditItem
      include JSON::Serializable

      getter id : String
      getter actor : String
      getter action : String
      getter outcome : String
      getter environment_id : UUID?
      getter created_at : Time

      def initialize(
        @id : String,
        @actor : String,
        @action : String,
        @outcome : String,
        @environment_id : UUID?,
        @created_at : Time,
      )
      end
    end

    struct AuditPage
      include JSON::Serializable

      getter items : Array(AuditItem)
      getter next_offset : Int32?
      getter observed_at : Time

      def initialize(@items : Array(AuditItem), @next_offset : Int32?, @observed_at : Time)
      end
    end

    struct OrganizationSettingsSummary
      include JSON::Serializable

      getter id : UUID
      getter slug : String
      getter name : String
      getter revision : Int64

      def initialize(@id : UUID, @slug : String, @name : String, @revision : Int64)
      end
    end

    struct SettingsView
      include JSON::Serializable

      getter organization : OrganizationSettingsSummary
      getter observed_at : Time

      def initialize(@organization : OrganizationSettingsSummary, @observed_at : Time)
      end
    end

    struct SecurityTokenItem
      include JSON::Serializable

      getter id : UUID
      getter account_id : String
      getter environment_id : UUID?
      getter created_at : Time
      getter expires_at : Time
      getter revoked : Bool

      def initialize(
        @id : UUID,
        @account_id : String,
        @environment_id : UUID?,
        @created_at : Time,
        @expires_at : Time,
        @revoked : Bool,
      )
      end
    end

    struct SecurityPolicy
      include JSON::Serializable

      getter shared_login : Bool
      getter token_lifetime_days : Int32
      getter browser_session_minutes : Int32
      getter role : String
      getter local_self_hosted_login : Bool

      def initialize(
        @shared_login : Bool,
        @token_lifetime_days : Int32,
        @browser_session_minutes : Int32,
        @role : String,
        @local_self_hosted_login : Bool,
      )
      end
    end

    struct SecurityView
      include JSON::Serializable

      getter items : Array(SecurityTokenItem)
      getter next_offset : Int32?
      getter observed_at : Time
      getter policy : SecurityPolicy

      def initialize(
        @items : Array(SecurityTokenItem),
        @next_offset : Int32?,
        @observed_at : Time,
        @policy : SecurityPolicy,
      )
      end
    end

    struct CreatedToken
      include JSON::Serializable

      getter token : String
      getter id : UUID

      def initialize(@token : String, @id : UUID)
      end
    end

    struct OperationsPage
      include JSON::Serializable

      getter items : Array(Hash(String, JSON::Any))
      getter total : Int64
      getter next_offset : Int32?
      getter next_cursor : String?
      getter skipped : Int64
      getter queue : String
      getter queues : Array(String)
      getter catalog_status : String
      getter schedule_controls : Bool
      getter observed_at : Time

      def initialize(
        @items : Array(Hash(String, JSON::Any)),
        @total : Int64,
        @next_offset : Int32?,
        @next_cursor : String?,
        @skipped : Int64,
        @queue : String,
        @queues : Array(String),
        @catalog_status : String,
        @schedule_controls : Bool,
        @observed_at : Time,
      )
      end
    end

    struct MfaStatus
      include JSON::Serializable

      getter enabled : Bool
      getter recovery_codes : Int64
      getter required : Bool
      getter pending_setup : Bool

      def initialize(
        @enabled : Bool,
        @recovery_codes : Int64,
        @required : Bool,
        @pending_setup : Bool,
      )
      end
    end

    struct MfaSetup
      include JSON::Serializable

      getter secret : String
      getter uri : String

      def initialize(@secret : String, @uri : String)
      end
    end

    struct MfaRecoveryCodes
      include JSON::Serializable

      getter recovery_codes : Array(String)

      def initialize(@recovery_codes : Array(String))
      end
    end

    struct OAuthTokenResponse
      include JSON::Serializable

      getter access_token : String
      getter token_type : String
      getter expires_in : Int64?
      getter refresh_token : String?
      getter id_token : String?
      getter scope : String?

      def initialize(
        @access_token : String,
        @token_type : String = "Bearer",
        @expires_in : Int64? = nil,
        @refresh_token : String? = nil,
        @id_token : String? = nil,
        @scope : String? = nil,
      )
      end
    end

    struct OAuthIntrospectResponse
      include JSON::Serializable

      getter active : Bool
      getter scope : String?
      getter client_id : String?
      getter sub : String?
      getter exp : Int64?
      getter token_type : String?

      def initialize(
        @active : Bool,
        @scope : String? = nil,
        @client_id : String? = nil,
        @sub : String? = nil,
        @exp : Int64? = nil,
        @token_type : String? = nil,
      )
      end
    end

    struct OAuthRevokeResponse
      include JSON::Serializable

      getter revoked : Bool

      def initialize(@revoked : Bool = true)
      end
    end

    struct OidcUserInfoResponse
      include JSON::Serializable

      getter sub : String
      getter email : String?
      getter name : String?
      getter organization_id : UUID?
      getter role : String?

      def initialize(
        @sub : String,
        @email : String? = nil,
        @name : String? = nil,
        @organization_id : UUID? = nil,
        @role : String? = nil,
      )
      end
    end

    struct OidcDiscoveryMetadata
      include JSON::Serializable

      getter issuer : String
      getter authorization_endpoint : String
      getter token_endpoint : String
      getter userinfo_endpoint : String
      getter jwks_uri : String
      getter registration_endpoint : String?
      getter revocation_endpoint : String
      getter introspection_endpoint : String
      getter pushed_authorization_request_endpoint : String
      getter scopes_supported : Array(String)
      getter response_types_supported : Array(String)
      getter grant_types_supported : Array(String)
      getter subject_types_supported : Array(String)
      getter id_token_signing_alg_values_supported : Array(String)
      getter token_endpoint_auth_methods_supported : Array(String)
      getter code_challenge_methods_supported : Array(String)
    end

    struct JwksDocument
      include JSON::Serializable

      getter keys : Array(Hash(String, JSON::Any))

      def initialize(@keys : Array(Hash(String, JSON::Any)))
      end
    end
  end

  struct Json(T)
    include Azu::Response

    getter response : JsonResponse

    def self.openapi_type : T.class
      T
    end

    def initialize(@response : JsonResponse)
    end

    def initialize(
      body : String = "{}",
      status : Int32 = 200,
      content_type : String = "application/json",
      headers : Hash(String, String)? = nil,
    )
      @response = JsonResponse.new(body, status: status, content_type: content_type, headers: headers)
    end

    def initialize(
      value,
      status : Int32 = 200,
      content_type : String = "application/json",
      headers : Hash(String, String)? = nil,
    )
      @response = JsonResponse.new(value, status: status, content_type: content_type, headers: headers)
    end

    def self.empty(status : Int32 = 200) : self
      new(JsonResponse.empty(status))
    end

    def self.redirect(location : String, status : Int32 = 303, headers : Hash(String, String)? = nil) : self
      new(JsonResponse.redirect(location, status: status, headers: headers))
    end

    delegate body, status, content_type, headers, render, write_to, to: @response
  end

  struct JsonResponse
    include Azu::Response

    getter body : String
    getter status : Int32
    getter content_type : String
    getter headers : Hash(String, String)?

    def initialize(
      @body : String = "{}",
      @status : Int32 = 200,
      @content_type : String = "application/json",
      @headers : Hash(String, String)? = nil,
    )
    end

    def initialize(
      value,
      @status : Int32 = 200,
      @content_type : String = "application/json",
      @headers : Hash(String, String)? = nil,
    )
      @body = value.to_json
    end

    def self.empty(status : Int32 = 200) : self
      new(Views::EmptyObject.new, status: status)
    end

    def self.redirect(location : String, status : Int32 = 303, headers : Hash(String, String)? = nil) : self
      merged = {"Location" => location}
      headers.try &.each { |k, v| merged[k] = v }
      new("", status: status, content_type: "", headers: merged)
    end

    def render : String
      @body
    end

    def write_to(context : HTTP::Server::Context) : Nil
      context.response.status_code = @status
      context.response.headers["Cache-Control"] ||= "no-store"
      @headers.try &.each do |k, v|
        context.response.headers[k] = v
      end
      if @status == 302 || @status == 303
        return
      end
      context.response.content_type = @content_type unless @content_type.empty?
      context.response << @body unless context.request.method == "HEAD"
    end
  end
end
