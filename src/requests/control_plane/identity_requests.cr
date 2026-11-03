require "azu"
require "../../services/control_plane/job_ports"

module JoobQUI::ControlPlane
  module RequestBoundedBody
    def self.read(context : HTTP::Server::Context, expected_content_type : String, max_bytes : Int32) : String
      raise ApiFailure.new(415, "unsupported_media_type") unless context.request.headers["Content-Type"]?.to_s.split(';').first == expected_content_type
      io = IO::Memory.new
      context.request.body.try { |body| IO.copy(body, io, max_bytes + 1) }
      raise ApiFailure.new(413, "request_too_large") if io.size > max_bytes
      io.to_s
    end
  end

  struct IdentityMfaCodeRequest
    include Azu::Request

    getter code : String
    getter password : String?

    def initialize(@code : String = "", @password : String? = nil)
    end

    def self.from_context(context : HTTP::Server::Context, require_password : Bool = false) : self
      body = JSON.parse(RequestBoundedBody.read(context, "application/json", 4096))
      code = body["code"].as_s
      password = require_password ? body["password"].as_s : body["password"]?.try(&.as_s?)
      new(code: code, password: password)
    rescue JSON::ParseException | TypeCastError | KeyError
      raise ApiFailure.new(422, "invalid_mfa_request")
    end
  end

  struct IdentityClientCreateRequest
    include Azu::Request

    getter name : String
    getter scopes : String
    getter environment_id : String?

    def initialize(@name : String = "", @scopes : String = "", @environment_id : String? = nil)
    end

    def environment_uuid : UUID?
      @environment_id.try { |s| UUID.new(s) }
    end

    def self.from_context(context : HTTP::Server::Context) : self
      body = JSON.parse(context.request.body.try(&.gets_to_end) || "{}")
      raise ApiFailure.new(422, "invalid_client_request") unless (body.as_h.keys - %w[name scopes environment_id]).empty?
      env = body["environment_id"]?.try(&.as_s?)
      UUID.new(env) if env
      new(name: body["name"].as_s, scopes: body["scopes"].as_s, environment_id: env)
    rescue ArgumentError | JSON::ParseException | TypeCastError | KeyError
      raise ApiFailure.new(422, "invalid_client_request")
    end
  end

  struct IdentityClientIdRequest
    include Azu::Request

    getter id : String

    def initialize(@id : String = "")
    end
  end
end
