require "jwt"
require "json"
require "uri"
require "uuid"
require "uuid/json"

module JoobQUI::Licensing
  class Failure < Exception
    getter http_status : Int32
    getter code : String

    def initialize(@http_status : Int32, @code : String)
      super(@code)
    end
  end

  # What a licence unlocks beyond its numeric limits. `SSO` rides on the `sso_allowed` claim (older licences carry no
  # feature list); every other feature is a name in the claims' `features`. A server enforces what its licence says.
  module Feature
    SSO          = "sso"
    AUDIT_EXPORT = "audit_export"

    ALL = [SSO, AUDIT_EXPORT]
  end

  # Community, Pro and Enterprise are the plans on sale. Starter and Team are retired: no longer sold, still honoured
  # with the limits and features they were bought with. New members go at the end: the wire form is the name.
  enum Tier
    Starter
    Team
    Enterprise
    Community
    Pro

    def wire : String
      to_s.downcase
    end

    def to_s : String
      super.downcase
    end

    def to_s(io : IO) : Nil
      io << wire
    end

    def to_json(json : JSON::Builder) : Nil
      json.string(wire)
    end

    def self.new(pull : JSON::PullParser)
      from_wire(pull.read_string)
    end

    def self.from_wire?(text : String?) : Tier?
      return nil if text.nil?
      case text.strip.downcase
      when "starter"    then Starter
      when "team"       then Team
      when "enterprise" then Enterprise
      when "community"  then Community
      when "pro"        then Pro
      else                   nil
      end
    end

    def self.from_wire(text : String?) : Tier
      from_wire?(text) || raise ArgumentError.new("Invalid tier: #{text}")
    end

    def self.parse?(value : String) : Tier?
      from_wire?(value)
    end

    def self.parse(value : String) : Tier
      from_wire?(value) || raise Failure.new(422, "invalid_license_tier")
    end

    def default_max_users : Int32
      case self
      in Community  then 3
      in Pro        then 0 # 0 denotes unlimited seats
      in Starter    then 5
      in Team       then 25
      in Enterprise then 0
      end
    end

    def default_max_deployments : Int32
      case self
      in Community  then 1
      in Pro        then 1
      in Starter    then 1
      in Team       then 3
      in Enterprise then 10
      end
    end

    def default_sso_allowed : Bool
      case self
      in Community  then false
      in Pro        then false
      in Starter    then false
      in Team       then true
      in Enterprise then true
      end
    end

    # The features beyond SSO (see `Feature`). The retired plans keep what they were sold with.
    def default_features : Array(String)
      case self
      in Community, Pro            then [] of String
      in Starter, Team, Enterprise then [Feature::AUDIT_EXPORT]
      end
    end

    # On sale (checkout or sales), as opposed to retired.
    def sold? : Bool
      case self
      in Community, Pro, Enterprise then true
      in Starter, Team              then false
      end
    end

    def max_users : Int32
      default_max_users
    end

    def max_deployments : Int32
      default_max_deployments
    end

    def sso_allowed? : Bool
      default_sso_allowed
    end

    def self.limits_for(tier_name : String) : NamedTuple(max_users: Int32, max_deployments: Int32, sso_allowed: Bool, features: Array(String))
      tier = parse(tier_name)
      {
        max_users:       tier.default_max_users,
        max_deployments: tier.default_max_deployments,
        sso_allowed:     tier.default_sso_allowed,
        features:        tier.default_features,
      }
    end
  end

  record Actor, organization_id : UUID, account_id : Int64, role : String, restricted : Bool = false
  # `arrears_since` is set only for a subscription whose renewal failed (past_due) without a refund or dispute: the start
  # of the unpaid period, from which the grace period is counted.
  record Subscription, customer_id : String, subscription_id : String, state : String, paid_until : Time, eligible : Bool, tier : String = "starter", arrears_since : Time? = nil

  record Deployment,
    id : UUID,
    organization_id : UUID,
    origin : String,
    disabled : Bool = false,
    name : String = "",
    last_heartbeat_at : Time? = nil,
    reported_users : Int32 = 0,
    reported_version : String? = nil do
    def callback : String
      "#{origin}/api/v1/saas/callback"
    end
  end

  struct EntitlementClaims
    include JSON::Serializable

    getter iss : String
    getter org : String
    getter cid : String
    getter origin : String
    getter tier : String
    getter max_users : Int32
    getter max_deployments : Int32
    getter sso_allowed : Bool
    getter iat : Int64
    getter exp : Int64
    # Absent from licences issued before features existed: `feature_list` then gives the tier's.
    getter features : Array(String)?

    def initialize(
      @iss : String,
      @org : String,
      @cid : String,
      @origin : String,
      @tier : String,
      @max_users : Int32,
      @max_deployments : Int32,
      @sso_allowed : Bool,
      @iat : Int64,
      @exp : Int64,
      @features : Array(String)? = nil,
    )
    end

    def feature_list : Array(String)
      @features || tier_enum.default_features
    end

    def organization_id : UUID
      UUID.new(@org)
    end

    def deployment_id : UUID
      UUID.new(@cid)
    end

    def expired?(now : Time = Time.utc) : Bool
      now.to_unix >= @exp
    end

    def issued_at : Time
      Time.unix(@iat)
    end

    def expires_at : Time
      Time.unix(@exp)
    end

    def tier_enum : Tier
      Tier.from_wire?(@tier) || Tier::Starter
    end
  end

  struct Entitlement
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
    # The freshly minted Pro entitlement token (Ed25519 JWT), when the deployment is eligible for Pro and not
    # revoked. Independent of `license_key` (the RS256 licence smart token); see `Licensing::ProToken`.
    getter pro_license_key : String?
    # The features beyond SSO this licence unlocks (`Feature`); `allows?` is how the server asks.
    getter features : Array(String) = [] of String

    def initialize(
      @eligible : Bool,
      @status : String,
      @tier : String,
      @max_users : Int32,
      @max_deployments : Int32,
      @sso_allowed : Bool,
      @paid_until : Time? = nil,
      @organization_id : UUID? = nil,
      @deployment_id : UUID? = nil,
      @license_key : String? = nil,
      @pro_license_key : String? = nil,
      @features : Array(String) = [] of String,
    )
    end

    def self.ineligible(status : String = "unlicensed", tier : String = "starter") : Entitlement
      t = Tier.from_wire?(tier) || Tier::Starter
      new(
        eligible: false,
        status: status,
        tier: t.wire,
        max_users: t.max_users,
        max_deployments: t.max_deployments,
        sso_allowed: t.sso_allowed?,
        features: t.default_features,
      )
    end

    # What a licence with no payment unlocks: the Community plan, for a licence that lapsed or cannot be renewed.
    def self.community(status : String, organization_id : UUID? = nil, deployment_id : UUID? = nil, paid_until : Time? = nil) : Entitlement
      t = Tier::Community
      new(
        eligible: true,
        status: status,
        tier: t.wire,
        max_users: t.max_users,
        max_deployments: t.max_deployments,
        sso_allowed: t.sso_allowed?,
        paid_until: paid_until,
        organization_id: organization_id,
        deployment_id: deployment_id,
        features: t.default_features,
      )
    end

    def self.from_claims(
      claims : EntitlementClaims,
      license_key : String,
      eligible : Bool = true,
      status : String = "active",
    ) : Entitlement
      new(
        eligible: eligible,
        status: status,
        tier: claims.tier,
        max_users: claims.max_users,
        max_deployments: claims.max_deployments,
        sso_allowed: claims.sso_allowed,
        paid_until: claims.expires_at,
        organization_id: claims.organization_id,
        deployment_id: claims.deployment_id,
        license_key: license_key,
        features: claims.feature_list,
      )
    end

    def tier_enum : Tier
      Tier.from_wire?(@tier) || Tier::Starter
    end

    def sso_allowed? : Bool
      @sso_allowed
    end

    # Whether this licence unlocks `feature` (a `Feature` name). SSO is the `sso_allowed` claim.
    def allows?(feature : String) : Bool
      feature == Feature::SSO ? @sso_allowed : @features.includes?(feature)
    end

    def unlimited_users? : Bool
      @max_users <= 0
    end
  end

  struct SmartToken
    PREFIX = "jq_lic_"

    getter raw : String
    getter jwt_token : String
    getter secret : String
    getter claims : EntitlementClaims

    def initialize(@raw : String, @jwt_token : String, @secret : String, @claims : EntitlementClaims)
    end

    def self.mint(claims : EntitlementClaims, secret : String, private_key : String, key_id : String? = nil) : String
      raise Failure.new(422, "invalid_secret_format") unless /\A[a-f0-9]{64}\z/i.matches?(secret)

      payload = {
        "iss"             => claims.iss,
        "org"             => claims.org,
        "cid"             => claims.cid,
        "origin"          => claims.origin,
        "tier"            => claims.tier,
        "max_users"       => claims.max_users,
        "max_deployments" => claims.max_deployments,
        "sso_allowed"     => claims.sso_allowed,
        "iat"             => claims.iat,
        "exp"             => claims.exp,
        "features"        => claims.feature_list,
      }

      jwt = if key_id && !key_id.empty?
              JWT.encode(payload, private_key, JWT::Algorithm::RS256, kid: key_id)
            else
              JWT.encode(payload, private_key, JWT::Algorithm::RS256)
            end

      "#{PREFIX}#{jwt}.#{secret}"
    end

    def self.parse(raw : String, public_keys : Hash(String, String) | String? = nil, verify : Bool = !public_keys.nil?) : SmartToken
      parse?(raw, public_keys, verify) || raise Failure.new(422, "invalid_license_token")
    end

    def self.parse?(raw : String, public_keys : Hash(String, String) | String? = nil, verify : Bool = !public_keys.nil?) : SmartToken?
      return nil unless raw.starts_with?(PREFIX)
      body = raw[PREFIX.size..]
      parts = body.split('.')
      return nil unless parts.size == 4

      secret = parts[3]
      return nil unless /\A[a-f0-9]{64}\z/i.matches?(secret)

      jwt_token = "#{parts[0]}.#{parts[1]}.#{parts[2]}"

      payload = if verify
                  case public_keys
                  when Hash(String, String)
                    decoded = JWT.decode(jwt_token, algorithm: JWT::Algorithm::RS256, verify: true, validate: false) do |header, _payload|
                      kid = header["kid"]?.try(&.as_s)
                      key = (kid && public_keys[kid]?) || public_keys.values.first? || raise Failure.new(422, "unknown_signing_key")
                      key
                    end
                    decoded[0]
                  when String
                    decoded = JWT.decode(jwt_token, key: public_keys, algorithm: JWT::Algorithm::RS256, verify: true, validate: false)
                    decoded[0]
                  else
                    return nil
                  end
                else
                  decoded = JWT.decode(jwt_token, key: "", algorithm: JWT::Algorithm::None, verify: false, validate: false)
                  decoded[0]
                end

      claims = EntitlementClaims.from_json(payload.to_json)
      new(raw: raw, jwt_token: jwt_token, secret: secret, claims: claims)
    rescue ex : JWT::Error | JSON::ParseException | Base64::Error | ArgumentError | TypeCastError | OpenSSL::Error | Failure
      nil
    end

    def expired?(now : Time = Time.utc) : Bool
      @claims.expired?(now)
    end

    # The signed JWT of a licence key, without the prefix and the deployment secret (which stays private).
    def self.signed_part(raw : String) : String
      raw.lchop(PREFIX).split('.')[0, 3].join('.')
    end
  end

  struct Identity
    include JSON::Serializable
    getter subject : String
    getter organization_id : UUID
    getter deployment_id : UUID
    getter name : String
    getter role : String
    getter expires_at : Int64

    def initialize(@subject, @organization_id, @deployment_id, @name, @role, @expires_at); end
  end

  module BillingStore
    abstract def customer(org : UUID) : String?
    abstract def attach_customer(org : UUID, customer : String) : String
    abstract def subscription_id(org : UUID) : String?
    abstract def eligible?(org : UUID) : Bool
    abstract def subscribed?(org : UUID) : Bool
    abstract def ensure_community(org : UUID) : Nil
    abstract def status(org : UUID) : String
    abstract def event_seen?(id : String) : Bool
    abstract def reconcile(org : UUID, &block : String -> Subscription) : Nil
    abstract def process_event(id : String, customer : String?, subscription : String?, &block : String -> Subscription) : Nil
    abstract def manual_override?(org : UUID) : Bool

    def admin(actor : Actor) : Nil
      raise Failure.new(403, "admin_required") unless actor.role == "admin" && !actor.restricted
    end
  end

  module DeploymentStore
    abstract def register(actor : Actor, origin : String, name : String = "") : {Deployment, String, String}
    abstract def deployments(org : UUID) : Array(Deployment)
    abstract def disable(actor : Actor, id : UUID) : Nil
    abstract def deployment(actor : Actor, id : UUID) : Deployment
    abstract def rotate_secret(actor : Actor, id : UUID) : {Deployment, String, String}
    abstract def heartbeat(deployment_id : UUID, secret : String, origin : String, active_users : Int32, version : String, instance_id : String? = nil, worker_count : Int32 = 0, pro_features : String = "", source_ip : String? = nil) : Entitlement
  end

  module AuthorizationStore
    abstract def authorize_oidc(actor : Actor, id : UUID, browser : String, challenge : String, state : String, redirect : String, scope : String, nonce : String) : String
  end

  abstract class LicenseStore
    include BillingStore
    include DeploymentStore
    include AuthorizationStore
  end

  abstract class BillingGateway
    abstract def customer(organization_id : UUID) : String
    abstract def checkout(customer_id : String, organization_id : UUID, key : String, tier : String = "pro") : String
    abstract def portal(customer_id : String) : String
    abstract def subscription(id : String) : Subscription
    abstract def customer_for_charge(id : String) : String

    # The tiers sold through Checkout (those with a price).
    def tiers : Array(String)
      %w[pro enterprise]
    end
  end

  abstract class RemoteIdentity
    abstract def exchange(code : String, verifier : String) : String
    abstract def identity(token : String) : Identity?
    abstract def revoke(token : String) : Nil
  end

  # Exact origins: callbacks cannot smuggle credentials, a path, query or fragment.
  # Where a self-hosted server receives the portal's one-time code after its admin signed in with JoobQ (connect).
  CONNECT_CALLBACK_PATH = "/api/v1/license/connect/callback"

  def self.connect_callback(origin : String) : String
    "#{origin}#{CONNECT_CALLBACK_PATH}"
  end

  def self.origin(value : String) : String
    raise Failure.new(422, "https_origin_required") if value.bytesize > 500
    uri = URI.parse(value)
    uri.scheme = uri.scheme.try(&.downcase)
    uri.host = uri.host.try(&.downcase)
    uri.port = nil if uri.port == 443
    raise Failure.new(422, "https_origin_required") unless uri.host.try { |host| /\A[A-Za-z0-9.-]+\z/.matches?(host) }
    raise Failure.new(422, "https_origin_required") unless uri.scheme == "https" && uri.host && !uri.host.not_nil!.empty? && uri.user.nil? && uri.password.nil? && {"", "/"}.includes?(uri.path) && uri.query.nil? && uri.fragment.nil?
    raise Failure.new(422, "https_origin_required") unless uri.port.nil? || (1..65535).includes?(uri.port.not_nil!)
    uri.path = ""
    uri.to_s.rstrip('/')
  rescue URI::Error | ArgumentError
    raise Failure.new(422, "https_origin_required")
  end
end
