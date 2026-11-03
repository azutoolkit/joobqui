module JoobQUI::ControlPlane
  module RequestBoundedBody
    def self.read(context : HTTP::Server::Context, expected_content_type : String, max_bytes : Int32, pre_read : String? = nil) : String
      raise ApiFailure.new(415, "unsupported_media_type") unless context.request.headers["Content-Type"]?.to_s.split(';').first == expected_content_type
      if pre_read
        raise ApiFailure.new(413, "request_too_large") if pre_read.bytesize > max_bytes
        return pre_read
      end
      io = IO::Memory.new
      context.request.body.try { |body| IO.copy(body, io, max_bytes + 1) }
      raise ApiFailure.new(413, "request_too_large") if io.size > max_bytes
      io.to_s
    end
  end

  struct IdentityMfaCodeRequest
    include Azu::Request

    getter code : String = ""
    getter password : String? = nil

    def initialize(@code : String = "", @password : String? = nil)
    end

    validate code, required: true, message: "invalid_mfa_request"

    def self.from_context(context : HTTP::Server::Context, require_password : Bool = false, pre_read : String? = nil) : self
      raw = RequestBoundedBody.read(context, "application/json", 4096, pre_read)
      req = from_json(raw)
      raise ApiFailure.new(422, "invalid_mfa_request") unless req.valid? && (!require_password || !req.password.nil?)
      req
    rescue JSON::ParseException | TypeCastError | KeyError
      raise ApiFailure.new(422, "invalid_mfa_request")
    end
  end

  struct IdentityClientCreateRequest
    include Azu::Request
    include JSON::Serializable::Strict

    getter name : String = ""
    getter scopes : String = ""
    getter environment_id : String? = nil

    def initialize(@name : String = "", @scopes : String = "", @environment_id : String? = nil)
    end

    validate name, required: true, message: "invalid_client_request"
    validate scopes, required: true, message: "invalid_client_request"
    validate environment_id, optional_uuid: true, message: "invalid_client_request"

    def environment_uuid : UUID?
      @environment_id.try { |s| UUID.new(s) }
    end

    def self.from_context(context : HTTP::Server::Context, pre_read : String? = nil) : self
      raw = pre_read || context.request.body.try(&.gets_to_end) || "{}"
      req = from_json(raw)
      req.environment_uuid
      raise ApiFailure.new(422, "invalid_client_request") unless req.valid?
      req
    rescue ArgumentError | JSON::ParseException | TypeCastError | KeyError
      raise ApiFailure.new(422, "invalid_client_request")
    end
  end

  struct IdentityClientIdRequest
    include Azu::Request

    getter id : String = ""

    def initialize(@id : String = "")
    end

    validate id, uuid: true, message: "invalid_client_request"

    def client_uuid : UUID
      UUID.new(@id)
    end

    def self.from_path(raw_id : String?) : self
      id = raw_id || raise ApiFailure.new(422, "invalid_client_request")
      req = new(id: id)
      raise ApiFailure.new(422, "invalid_client_request") unless req.valid?
      req.client_uuid
      req
    rescue ArgumentError
      raise ApiFailure.new(422, "invalid_client_request")
    end
  end
end
