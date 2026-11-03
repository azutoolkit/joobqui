module JoobQUI::ControlPlane
  struct ManagementRequest
    include Azu::Request
    include JSON::Serializable::Strict

    def self.validate_empty!(body : JSON::Any) : self
      raise ApiFailure.new(422, "invalid_management_request") unless body.as_h.empty?
      from_json("{}")
    end
  end

  struct ManagementAccessSaveRequest
    include Azu::Request
    include JSON::Serializable::Strict

    getter email : String = ""
    getter role : String = ""

    def initialize(@email : String = "", @role : String = "")
    end

    validate email, size: 3..254, match: /@/, message: "invalid_management_request"
    validate role, in: %w[viewer operator admin], message: "invalid_management_request"

    def self.from_payload(body : JSON::Any) : self
      raise ApiFailure.new(422, "invalid_management_request") unless (body.as_h.keys - %w[email role]).empty?
      email = body["email"].as_s
      raise ApiFailure.new(422, "invalid_management_request") unless (3..254).includes?(email.bytesize)
      req = from_json(body.to_json)
      raise ApiFailure.new(422, "invalid_management_request") unless req.valid?
      req
    rescue JSON::ParseException | TypeCastError | KeyError
      raise ApiFailure.new(422, "invalid_management_request")
    end
  end

  struct ManagementSettingsSaveRequest
    include Azu::Request
    include JSON::Serializable::Strict

    getter name : String? = nil
    getter revision : Int64 = 0_i64

    def initialize(@name : String? = nil, @revision : Int64 = 0_i64)
    end

    validate name, stripped_bytesize: 1..200, message: "invalid_management_request"

    def self.from_payload(body : JSON::Any) : self
      raise ApiFailure.new(422, "invalid_management_request") unless (body.as_h.keys - %w[name revision]).empty?
      body["revision"].as_i64
      req = from_json(body.to_json)
      raise ApiFailure.new(422, "invalid_management_request") unless req.valid?
      req
    rescue JSON::ParseException | TypeCastError | KeyError
      raise ApiFailure.new(422, "invalid_management_request")
    end
  end

  struct ManagementEnvironmentSettingsRequest
    include Azu::Request
    include JSON::Serializable::Strict

    getter name : String? = nil
    getter revision : Int64 = 0_i64
    getter enabled : Bool = true

    def initialize(@name : String? = nil, @revision : Int64 = 0_i64, @enabled : Bool = true)
    end

    validate name, stripped_bytesize: 1..200, message: "invalid_management_request"

    def self.from_payload(body : JSON::Any) : self
      raise ApiFailure.new(422, "invalid_management_request") unless (body.as_h.keys - %w[name revision enabled]).empty?
      body["enabled"].as_bool
      body["revision"].as_i64
      req = from_json(body.to_json)
      raise ApiFailure.new(422, "invalid_management_request") unless req.valid?
      req
    rescue JSON::ParseException | TypeCastError | KeyError
      raise ApiFailure.new(422, "invalid_management_request")
    end
  end

  struct ManagementTokenCreateRequest
    include Azu::Request
    include JSON::Serializable::Strict

    getter environment_id : String? = nil

    def initialize(@environment_id : String? = nil)
    end

    validate environment_id, optional_uuid: true, message: "invalid_management_request"

    def self.from_payload(body : JSON::Any) : self
      raise ApiFailure.new(422, "invalid_management_request") unless (body.as_h.keys - %w[environment_id]).empty?
      req = from_json(body.to_json)
      raise ApiFailure.new(422, "invalid_management_request") unless req.valid?
      req
    rescue JSON::ParseException | TypeCastError | KeyError
      raise ApiFailure.new(422, "invalid_management_request")
    end
  end

  struct ManagementAlertSaveRequest
    include Azu::Request
    include JSON::Serializable::Strict

    getter environment_id : String = ""
    getter name : String? = nil
    getter metric : String = ""
    getter threshold : Int64 = 1_i64
    getter enabled : Bool = true
    getter revision : Int64 = 0_i64

    def initialize(
      @environment_id : String = "",
      @name : String? = nil,
      @metric : String = "",
      @threshold : Int64 = 1_i64,
      @enabled : Bool = true,
      @revision : Int64 = 0_i64,
    )
    end

    validate name, stripped_bytesize: 1..200, message: "invalid_management_request"
    validate metric, in: %w[dead delayed processed_total completed_total retries_total], message: "invalid_management_request"
    validate threshold, in: 1_i64..1_000_000_000_000_i64, message: "invalid_management_request"

    def self.from_payload(body : JSON::Any) : self
      raise ApiFailure.new(422, "invalid_management_request") unless (body.as_h.keys - %w[environment_id name metric threshold enabled revision]).empty?
      body["threshold"].as_i64
      body["enabled"].as_bool
      body["revision"].as_i64
      req = from_json(body.to_json)
      raise ApiFailure.new(422, "invalid_management_request") unless req.valid?
      req
    rescue JSON::ParseException | TypeCastError | KeyError
      raise ApiFailure.new(422, "invalid_management_request")
    end
  end

  struct ManagementAlertRemoveRequest
    include Azu::Request
    include JSON::Serializable::Strict

    getter environment_id : String? = nil
    getter revision : Int64 = 0_i64

    def initialize(@environment_id : String? = nil, @revision : Int64 = 0_i64)
    end

    def self.from_payload(body : JSON::Any) : self
      raise ApiFailure.new(422, "invalid_management_request") unless (body.as_h.keys - %w[environment_id revision]).empty?
      body["revision"].as_i64
      from_json(body.to_json)
    rescue JSON::ParseException | TypeCastError | KeyError
      raise ApiFailure.new(422, "invalid_management_request")
    end
  end
end
