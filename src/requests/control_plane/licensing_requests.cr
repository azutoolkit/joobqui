require "azu"
require "uuid"
require "./auth_requests"

module JoobQUI::ControlPlane
  struct LicensingRequest
    include Azu::Request
    include JSON::Serializable::Strict

    def self.validate_empty!(body : JSON::Any) : self
      raise ApiFailure.new(422, "invalid_license_request") unless body.as_h.empty?
      from_json("{}")
    end
  end

  struct LicensingRegisterDeploymentRequest
    include Azu::Request
    include JSON::Serializable::Strict

    getter origin : String

    def initialize(@origin : String = "")
    end

    validate origin, required: true, message: "invalid_license_request"

    def self.from_payload(body : JSON::Any) : self
      raise ApiFailure.new(422, "invalid_deployment_request") unless body.as_h.keys == ["origin"]
      req = from_json(body.to_json)
      raise ApiFailure.new(422, "invalid_license_request") unless req.valid?
      req
    rescue ex : ApiFailure
      raise ex
    rescue JSON::ParseException | TypeCastError | KeyError
      raise ApiFailure.new(422, "invalid_license_request")
    end
  end

  struct LicensingAuthorizeRequest
    include Azu::Request
    include JSON::Serializable::Strict

    getter challenge : String
    getter client_id : String
    getter redirect_uri : String
    getter state : String
    getter scope : String?
    getter nonce : String?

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
end
