module JoobQUI::ControlPlane
  struct ManagementRequest
    include Azu::Request
    include JSON::Serializable::Strict

    def self.validate_empty!(body : JSON::Any) : self
      raise ApiFailure.new(422, "invalid_management_request") unless body.as_h.empty?
      from_json("{}")
    end
  end

  # The token of an invitation link.
  struct InvitationTokenRequest
    include Azu::Request
    include JSON::Serializable::Strict

    getter token : String = ""

    def initialize(@token : String = "")
    end

    validate token, size: 20..128, message: "invitation_not_found"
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
end
