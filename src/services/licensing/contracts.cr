require "jwt"
require "json"
require "uri"
require "uuid"
require "uuid/json"

module JoobQUI::Licensing
  # The most extra deployments one organization can be granted: the `billing_accounts.extra_deployments` check, the add-on
  # quantity (1 to 100) the portal reads as licensed, and what `platform:extra-deployments` accepts. A typo guard, not a
  # product limit: Pro sells extras without a cap (`Tier#max_extra_deployments` is nil).
  EXTRA_DEPLOYMENTS_CEILING = 100

  class Failure < Exception
    getter http_status : Int32
    getter code : String

    def initialize(@http_status : Int32, @code : String)
      super(@code)
    end
  end

  enum Tier
    Enterprise
    Pro

    def wire : String
      to_s.downcase
    end

    # Sold through Checkout by card. Enterprise is sold by order form and invoice (`self_serve` in
    # catalog/pricing.json): its Stripe price licenses a subscription made for the customer, never a Checkout session.
    def self_serve? : Bool
      pro?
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
      when "pro"        then Pro
      when "enterprise" then Enterprise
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
      in Pro        then 0 # 0 denotes unlimited seats
      in Enterprise then 0 # 0 denotes unlimited seats
      end
    end

    def default_max_deployments : Int32
      case self
      in Pro        then 1
      in Enterprise then 100
      end
    end

    # Whether the tier sells extra deployments on top of its own (Pro: yes, added by hand on request).
    def sells_extra_deployments? : Bool
      case self
      in Pro        then true
      in Enterprise then false
      end
    end

    # The most extra deployments the tier sells: nil is no product cap (Pro). The platform command still refuses more than
    # `EXTRA_DEPLOYMENTS_CEILING`, the technical bound the database check and the add-on quantity the portal reads share.
    def max_extra_deployments : Int32?
      case self
      in Pro        then nil
      in Enterprise then 0
      end
    end

    # The soft limit of instances running under one licence at the same time (distinct instance ids that checked in
    # within the last hour): replicas and blue/green deploys fit under it; 0 is unlimited. Above it the portal flags
    # and notifies, and withholds the Pro key from the instances above it unless the platform turns enforcement off
    # (`JOOBQUI_INSTANCE_LIMIT_ENFORCE=false`).
    def default_max_instances : Int32
      case self
      in Pro        then 2
      in Enterprise then 0
      end
    end

    def default_sso_allowed : Bool
      case self
      in Pro        then false
      in Enterprise then true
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

    def self.limits_for(tier_name : String) : NamedTuple(max_users: Int32, max_deployments: Int32, sso_allowed: Bool)
      tier = parse(tier_name)
      {
        max_users:       tier.default_max_users,
        max_deployments: tier.default_max_deployments,
        sso_allowed:     tier.default_sso_allowed,
      }
    end
  end

  # `restricted`: an environment-scoped credential. `person`: a person signed in themselves (a console session or their
  # own token), not a machine client acting for them.
  record Actor, organization_id : UUID, account_id : Int64, role : String, restricted : Bool = false, person : Bool = true
  # `arrears_since` is set only for a subscription whose renewal failed (past_due) without a refund or dispute: the start
  # of the unpaid period, from which the grace period is counted.
  # `renewal_since` is the start of a period whose invoice Stripe has made but not charged yet (it charges about an hour
  # after the period starts): the subscription is still `active`, nothing failed, nothing is paid for the new period.
  # `add_on_quantity` is the sum of the extra-deployment add-on items' quantities of a licensed subscription.
  record Subscription, customer_id : String, subscription_id : String, state : String, paid_until : Time, eligible : Bool, tier : String = "pro", arrears_since : Time? = nil, renewal_since : Time? = nil, add_on_quantity : Int32 = 0

  record Deployment,
    id : UUID,
    organization_id : UUID,
    origin : String,
    disabled : Bool = false,
    name : String = "",
    last_heartbeat_at : Time? = nil,
    reported_users : Int32 = 0,
    reported_version : String? = nil,
    anomaly_flags : Array(String) = [] of String,
    signed_checkins : Bool = false do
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
    )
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
      Tier.from_wire?(@tier) || Tier::Pro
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
    )
    end

    def self.ineligible(status : String = "unlicensed", tier : String = "pro") : Entitlement
      t = Tier.from_wire?(tier) || Tier::Pro
      new(
        eligible: false,
        status: status,
        tier: t.wire,
        max_users: t.max_users,
        max_deployments: t.max_deployments,
        sso_allowed: t.sso_allowed?,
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
      )
    end

    def tier_enum : Tier
      Tier.from_wire?(@tier) || Tier::Pro
    end

    def sso_allowed? : Bool
      @sso_allowed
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

      claims = if verify
                 verified_claims(jwt_token, public_keys) || return nil
               else
                 decoded = JWT.decode(jwt_token, key: "", algorithm: JWT::Algorithm::None, verify: false, validate: false)
                 EntitlementClaims.from_json(decoded[0].to_json)
               end
      new(raw: raw, jwt_token: jwt_token, secret: secret, claims: claims)
    rescue ex : JWT::Error | JSON::ParseException | Base64::Error | ArgumentError | TypeCastError | OpenSSL::Error | Failure
      nil
    end

    def expired?(now : Time = Time.utc) : Bool
      @claims.expired?(now)
    end

    # The claims of a licence's signed part (the JWT alone, without the prefix and the deployment secret) when its RS256
    # signature checks out against *public_keys*; nil otherwise, and always nil without keys (never decoded unverified).
    def self.verified_claims(jwt_token : String, public_keys : Hash(String, String) | String?) : EntitlementClaims?
      payload = case public_keys
                when Hash(String, String)
                  decoded = JWT.decode(jwt_token, algorithm: JWT::Algorithm::RS256, verify: true, validate: false) do |header, _payload|
                    kid = header["kid"]?.try(&.as_s)
                    # A licence that names a key the ring does not hold is refused; one with no key id (the first
                    # licences) is read with the first key.
                    key = (kid ? public_keys[kid]? : public_keys.values.first?) || raise Failure.new(422, "unknown_signing_key")
                    key
                  end
                  decoded[0]
                when String
                  JWT.decode(jwt_token, key: public_keys, algorithm: JWT::Algorithm::RS256, verify: true, validate: false)[0]
                else
                  return nil
                end
      EntitlementClaims.from_json(payload.to_json)
    rescue ex : JWT::Error | JSON::ParseException | Base64::Error | ArgumentError | TypeCastError | OpenSSL::Error | Failure
      nil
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
    abstract def status(org : UUID) : String
    abstract def event_seen?(id : String) : Bool
    abstract def reconcile(org : UUID, &block : String -> Subscription) : Nil
    abstract def process_event(id : String, customer : String?, subscription : String?, &block : String -> Subscription) : Nil
    abstract def manual_override?(org : UUID) : Bool

    # Whether the organization is on its trial (licensed with an end date and no subscription).
    def trial?(org : UUID) : Bool
      false
    end

    def admin(actor : Actor) : Nil
      raise Failure.new(403, "admin_required") unless actor.role == "admin" && !actor.restricted
    end

    # A row of the audit log for a money-moving call an administrator made (checkout, billing portal). Stores that keep no
    # audit log do nothing.
    def record_billing(actor : Actor, action : String, detail : String) : Nil
    end

    # The Terms acceptance Checkout reported for *customer*'s organization. Stores that keep no acceptances do nothing.
    def record_terms_acceptance(customer : String, version : String, email : String?) : Nil
    end
  end

  module DeploymentStore
    abstract def register(actor : Actor, origin : String, name : String = "") : {Deployment, String, String}
    abstract def deployments(org : UUID) : Array(Deployment)
    abstract def disable(actor : Actor, id : UUID) : Nil
    abstract def deployment(actor : Actor, id : UUID) : Deployment
    abstract def rotate_secret(actor : Actor, id : UUID) : {Deployment, String, String}
    abstract def heartbeat(deployment_id : UUID, secret : String, origin : String, active_users : Int32, version : String, instance_id : String? = nil, worker_count : Int32 = 0, pro_features : String = "", source_ip : String? = nil, signature : CheckinSignature? = nil) : Entitlement
  end

  module AuthorizationStore
    abstract def authorize_oidc(actor : Actor, id : UUID, browser : String, challenge : String, state : String, redirect : String, scope : String, nonce : String) : String
  end

  abstract class LicenseStore
    include BillingStore
    include DeploymentStore
    include AuthorizationStore
  end

  # A Checkout session that can still be paid: the plan it sells (nil for one made before plans were recorded) and
  # its address.
  record OpenCheckout, id : String, plan : String?, url : String?

  abstract class BillingGateway
    abstract def customer(organization_id : UUID) : String
    abstract def checkout(customer_id : String, organization_id : UUID, key : String, plan : Plan) : String
    abstract def portal(customer_id : String) : String
    abstract def subscription(id : String) : Subscription
    abstract def customer_for_charge(id : String) : String

    # Whether the customer has a subscription that is not cancelled, paid or not. A second one would be billed beside it.
    def open_subscription?(customer_id : String) : Bool
      false
    end

    # The customer's Checkout sessions that can still be paid.
    def open_checkouts(customer_id : String) : Array(OpenCheckout)
      [] of OpenCheckout
    end

    def expire_checkout(id : String) : Nil
    end

    # The base plans sold through Checkout (those with a price, of a self-serve tier).
    def plans : Array(Plan)
      Plan::BASE.values.select(&.tier.self_serve?)
    end

    def tiers : Array(String)
      plans.map(&.tier.wire).uniq!
    end
  end

  abstract class RemoteIdentity
    abstract def exchange(code : String, verifier : String) : String
    abstract def identity(token : String) : Identity?
    abstract def revoke(token : String) : Nil
  end

  # Exact origins: callbacks cannot smuggle credentials, a path, query or fragment.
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
