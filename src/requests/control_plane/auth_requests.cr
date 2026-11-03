Schema::Validation.predicates do
  def stripped_bytesize?(value : String, range : Range) : Bool
    range.includes?(value.strip.bytesize)
  end

  def stripped_bytesize?(value : Nil, range : Range) : Bool
    true
  end

  def printable_name?(value : String, range : Range) : Bool
    stripped = value.strip
    range.includes?(stripped.size) && !stripped.each_char.any?(&.ascii_control?)
  end

  def uuid?(value : String, expected : Bool) : Bool
    (!UUID.parse?(value).nil?) == expected
  end

  def optional_uuid?(value : String?, expected : Bool) : Bool
    return true if value.nil?
    (!UUID.parse?(value).nil?) == expected
  end

  def no_reserved_keys?(value : Hash(String, JSON::Any), reserved : Array(String)) : Bool
    reserved.none? { |key| value.has_key?(key) }
  end
end

module JoobQUI::ControlPlane
  struct PasswordLoginRequest
    include Azu::Request
    include JSON::Serializable::Strict

    getter email : String = ""
    getter password : String = ""
    getter organization_id : String? = nil

    def initialize(@email : String = "", @password : String = "", @organization_id : String? = nil)
    end

    validate email, required: true, message: "invalid_login_request"
    validate password, required: true, message: "invalid_login_request"

    def self.from_context(context : HTTP::Server::Context, pre_read : String? = nil) : self
      raw = RequestBoundedBody.read(context, "application/json", 4096, pre_read)
      req = from_json(raw)
      raise ApiFailure.new(422, "invalid_login_request") unless req.valid?
      req
    rescue JSON::ParseException | TypeCastError | KeyError
      raise ApiFailure.new(422, "invalid_login_request")
    end
  end

  struct MfaLoginChallengeRequest
    include Azu::Request
    include JSON::Serializable::Strict

    getter challenge : String = ""
    getter code : String = ""

    def initialize(@challenge : String = "", @code : String = "")
    end

    validate challenge, required: true, message: "invalid_login_request"
    validate code, required: true, message: "invalid_login_request"

    def self.from_context(context : HTTP::Server::Context, pre_read : String? = nil) : self
      raw = RequestBoundedBody.read(context, "application/json", 4096, pre_read)
      req = from_json(raw)
      raise ApiFailure.new(422, "invalid_login_request") unless req.valid?
      req
    rescue JSON::ParseException | TypeCastError | KeyError
      raise ApiFailure.new(422, "invalid_login_request")
    end
  end
end
