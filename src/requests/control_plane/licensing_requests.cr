module JoobQUI::ControlPlane
  struct CustomerSignUpRequest
    include Azu::Request
    include JSON::Serializable::Strict

    getter email : String = ""
    getter username : String = ""
    getter password : String = ""
    getter organization_name : String = ""
    getter organization_slug : String? = nil
    # Ticking the box for the Terms of Service and the Privacy Policy; missing or false is refused (`terms_not_accepted`).
    getter accept_terms : Bool = false

    def initialize(
      @email : String = "",
      @username : String = "",
      @password : String = "",
      @organization_name : String = "",
      @organization_slug : String? = nil,
      @accept_terms : Bool = false,
    )
    end

    validate email, required: true, message: "invalid_signup_request"
    validate username, required: true, message: "invalid_signup_request"
    validate password, required: true, message: "invalid_signup_request"
    validate organization_name, required: true, message: "invalid_signup_request"

    def self.from_context(context : HTTP::Server::Context, pre_read : String? = nil) : self
      raw = RequestBoundedBody.read(context, "application/json", 4096, pre_read)
      req = from_json(raw)
      raise ApiFailure.new(422, "invalid_signup_request") unless req.valid?
      req
    rescue JSON::ParseException | TypeCastError | KeyError
      raise ApiFailure.new(422, "invalid_signup_request")
    end
  end

  struct LicensingRequest
    include Azu::Request
    include JSON::Serializable::Strict

    def self.validate_empty!(body : JSON::Any) : self
      raise ApiFailure.new(422, "invalid_license_request") unless body.as_h.empty?
      from_json("{}")
    end
  end

  # `POST /v1/licensing/checkout` body: the tier to buy (`pro` when omitted) and its billing interval, `billing`
  # (`monthly` or `yearly`; Pro monthly and Enterprise yearly when omitted). Both are checked by `Billing#checkout`
  # (unknown, or not self-serve, answers 422 with its own code).
  struct LicensingCheckoutRequest
    include Azu::Request
    include JSON::Serializable::Strict

    getter tier : String? = nil
    getter billing : String? = nil

    def initialize(@tier : String? = nil, @billing : String? = nil)
    end
  end

  struct LicensingRegisterDeploymentRequest
    include Azu::Request
    include JSON::Serializable::Strict

    getter origin : String = ""
    getter name : String = ""

    def initialize(@origin : String = "", @name : String = "")
    end

    validate origin, required: true, message: "invalid_license_request"

    def self.from_payload(body : JSON::Any) : self
      keys = body.as_h.keys
      unless body.as_h.has_key?("origin") && (keys - %w[origin name]).empty?
        raise ApiFailure.new(422, "invalid_deployment_request")
      end
      req = from_json(body.to_json)
      raise ApiFailure.new(422, "invalid_license_request") unless req.valid?
      req
    rescue ex : ApiFailure
      raise ex
    rescue JSON::ParseException | TypeCastError | KeyError
      raise ApiFailure.new(422, "invalid_license_request")
    end
  end

  struct LicensingHeartbeatRequest
    include Azu::Request
    include JSON::Serializable::Strict

    getter origin : String = ""
    getter active_users : Int32 = 0
    getter version : String = ""
    # Pro usage telemetry (optional; older clients omit these). Advisory only — surfaced to the platform admin.
    getter instance_id : String? = nil
    getter worker_count : Int32 = 0
    getter pro_features : Array(String) = [] of String

    def initialize(
      @origin : String = "",
      @active_users : Int32 = 0,
      @version : String = "",
      @instance_id : String? = nil,
      @worker_count : Int32 = 0,
      @pro_features : Array(String) = [] of String,
    )
    end

    validate origin, required: true, message: "invalid_license_request"
    validate active_users, gte: 0, message: "invalid_license_request"
    validate version, required: true, message: "invalid_license_request"

    # A bounded, cleaned instance id for storage (NULL when absent/degenerate).
    def clean_instance_id : String?
      value = @instance_id.try(&.strip.presence) || return nil
      return nil unless /\A[A-Za-z0-9._:-]{1,128}\z/.matches?(value)
      value
    end

    # Cleaned, bounded, de-duplicated Pro feature names (comma-joined for storage). The incoming list is truncated
    # before any work is done, so a large array cannot amplify CPU/memory.
    def clean_features : String
      @pro_features
        .first(64)
        .map(&.strip)
        .select { |f| /\A[A-Za-z0-9_.-]{1,64}\z/.matches?(f) }
        .uniq
        .first(32)
        .join(",")
    end

    def self.from_payload(body : JSON::Any) : self
      hash = body.as_h? || raise ApiFailure.new(422, "invalid_heartbeat_request")
      req = from_json(body.to_json)
      raise ApiFailure.new(422, "invalid_license_request") unless req.valid?
      req
    rescue ex : ApiFailure
      raise ex
    rescue JSON::ParseException | TypeCastError | KeyError | ArgumentError
      raise ApiFailure.new(422, "invalid_license_request")
    end
  end

  struct PlatformLicenseOverrideRequest
    include Azu::Request
    include JSON::Serializable::Strict

    getter tier : String = "pro"
    getter state : String = "active"
    getter max_users : Int32 = 0
    getter max_deployments : Int32 = 1
    getter sso_allowed : Bool = false
    getter paid_until : Time? = nil

    def initialize(
      @tier : String = "pro",
      @state : String = "active",
      @max_users : Int32 = 0,
      @max_deployments : Int32 = 1,
      @sso_allowed : Bool = false,
      @paid_until : Time? = nil,
    )
    end

    validate tier, required: true, message: "invalid_license_override"
    validate state, required: true, message: "invalid_license_override"
    validate max_users, required: true, message: "invalid_license_override"
    validate max_deployments, required: true, message: "invalid_license_override"

    def self.from_context(context : HTTP::Server::Context, pre_read : String? = nil) : self
      raw = RequestBoundedBody.read(context, "application/json", 4096, pre_read)
      req = from_json(raw)
      raise ApiFailure.new(422, "invalid_license_override") unless req.valid?
      req
    rescue JSON::ParseException | TypeCastError | KeyError
      raise ApiFailure.new(422, "invalid_license_override")
    end
  end

  # `PATCH /v1/platform/organizations/:id/pro-key-ttl` body: the per-customer Pro key lifetime in days, or null to
  # clear the override (fall back to the platform default `JOOBQUI_PRO_KEY_TTL_DAYS`).
  struct PlatformProKeyTtlRequest
    include Azu::Request
    include JSON::Serializable::Strict

    getter pro_key_ttl_days : Int32? = nil

    def initialize(@pro_key_ttl_days : Int32? = nil)
    end

    def self.from_context(context : HTTP::Server::Context, pre_read : String? = nil) : self
      raw = RequestBoundedBody.read(context, "application/json", 1024, pre_read)
      req = from_json(raw)
      if days = req.pro_key_ttl_days
        raise ApiFailure.new(422, "invalid_pro_key_ttl") unless (1..3650).includes?(days)
      end
      req
    rescue JSON::ParseException | TypeCastError | KeyError
      raise ApiFailure.new(422, "invalid_pro_key_ttl")
    end
  end

  # `POST /v1/licensing/pro-token` body: the Pro key to mint; only `trial` (once per organization) exists.
  struct LicensingProTokenRequest
    include Azu::Request
    include JSON::Serializable::Strict

    getter type : String = ""

    def initialize(@type : String = "")
    end

    def self.from_context(context : HTTP::Server::Context, pre_read : String? = nil) : self
      raw = RequestBoundedBody.read(context, "application/json", 1024, pre_read)
      req = from_json(raw.presence || "{}")
      raise ApiFailure.new(422, "invalid_pro_key_type") unless req.type == "trial"
      req
    rescue JSON::ParseException | TypeCastError | KeyError
      raise ApiFailure.new(422, "invalid_pro_key_type")
    end
  end

  struct LicensingAuthorizeRequest
    include Azu::Request
    include JSON::Serializable::Strict

    getter challenge : String = ""
    getter client_id : String = ""
    getter redirect_uri : String = ""
    getter state : String = ""
    getter scope : String? = nil
    getter nonce : String? = nil

    def initialize(
      @challenge : String = "",
      @client_id : String = "",
      @redirect_uri : String = "",
      @state : String = "",
      @scope : String? = nil,
      @nonce : String? = nil,
    )
    end

    validate challenge, required: true, message: "invalid_license_request"
    validate client_id, uuid: true, message: "invalid_license_request"
    validate redirect_uri, required: true, message: "invalid_license_request"
    validate state, required: true, message: "invalid_license_request"

    def client_uuid : UUID
      UUID.new(@client_id)
    end

    def resolved_scope : String
      @scope || "selfhost:operate"
    end

    def resolved_nonce : String
      @nonce || ""
    end

    def self.from_payload(body : JSON::Any) : self
      keys = body.as_h.keys
      unless (keys - %w[challenge client_id redirect_uri state scope nonce]).empty? && %w[challenge client_id redirect_uri state].all? { |key| body.as_h.has_key?(key) }
        raise ApiFailure.new(422, "invalid_authorization_request")
      end
      req = from_json(body.to_json)
      raise ApiFailure.new(422, "invalid_license_request") unless req.valid?
      req
    rescue ex : ApiFailure
      raise ex
    rescue ArgumentError | JSON::ParseException | TypeCastError | KeyError
      raise ApiFailure.new(422, "invalid_license_request")
    end
  end

  # Bodies of the connect flows. Each is read with `from_context` (bounded, `application/json`, unknown keys refused);
  # a malformed body is the one 422 `code` given.
  module ConnectBody
    macro included
      def self.from_context(context : HTTP::Server::Context, pre_read : String? = nil) : self
        raw = RequestBoundedBody.read(context, "application/json", 4096, pre_read)
        from_json(raw.presence || "{}")
      rescue JSON::ParseException | TypeCastError | KeyError
        raise ApiFailure.new(422, "invalid_connect_request")
      end
    end
  end

  # `POST /v1/licensing/device/authorize`: a self-hosted server asking to be connected (RFC 8628 §3.1). `public_key` is
  # its installation key (base64 Ed25519), which its check-ins will be signed with.
  struct LicensingDeviceAuthorizeRequest
    include Azu::Request
    include JSON::Serializable::Strict
    include ConnectBody

    getter origin : String = ""
    getter name : String = ""
    getter software_version : String = ""
    getter public_key : String? = nil

    def initialize(@origin : String = "", @name : String = "", @software_version : String = "", @public_key : String? = nil)
    end
  end

  # `POST /v1/licensing/device/token`: the server polling with its device code (RFC 8628 §3.4).
  struct LicensingDeviceTokenRequest
    include Azu::Request
    include JSON::Serializable::Strict
    include ConnectBody

    getter device_code : String = ""
    getter grant_type : String? = nil

    def initialize(@device_code : String = "", @grant_type : String? = nil)
    end
  end

  # `POST /v1/licensing/device/approve|deny`: the code the admin read on their server.
  struct LicensingDeviceDecisionRequest
    include Azu::Request
    include JSON::Serializable::Strict
    include ConnectBody

    getter user_code : String = ""

    def initialize(@user_code : String = "")
    end
  end

  # `POST /v1/licensing/enrollment-tokens`: an enrollment token for unattended installs. `expires_in_hours` 1–168
  # (default 24), `max_uses` 1–10 (default 1), `allowed_origin` optional (the only address it may connect).
  struct LicensingEnrollmentTokenCreateRequest
    include Azu::Request
    include JSON::Serializable::Strict
    include ConnectBody

    getter name : String = ""
    getter allowed_origin : String? = nil
    getter expires_in_hours : Int32 = 24
    getter max_uses : Int32 = 1

    def initialize(@name : String = "", @allowed_origin : String? = nil, @expires_in_hours : Int32 = 24, @max_uses : Int32 = 1)
    end
  end

  # `POST /v1/licensing/enroll`: a server presenting an enrollment token.
  struct LicensingTokenEnrollRequest
    include Azu::Request
    include JSON::Serializable::Strict
    include ConnectBody

    getter token : String = ""
    getter origin : String = ""
    getter name : String = ""
    getter software_version : String = ""
    getter public_key : String? = nil

    def initialize(@token : String = "", @origin : String = "", @name : String = "", @software_version : String = "", @public_key : String? = nil)
    end

    def inspect(io : IO) : Nil
      io << "LicensingTokenEnrollRequest([redacted])"
    end
  end

  # `PATCH /v1/platform/organizations/:id/instance-limit`: the soft limit of instances per licence (0 = unlimited), or
  # null for the tier's default.
  struct PlatformInstanceLimitRequest
    include Azu::Request
    include JSON::Serializable::Strict
    include ConnectBody

    getter max_instances : Int32? = nil

    def initialize(@max_instances : Int32? = nil)
    end
  end
end
