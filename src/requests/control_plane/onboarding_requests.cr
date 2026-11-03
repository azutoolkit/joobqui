require "azu"
require "./auth_requests"

module JoobQUI::ControlPlane
  struct OnboardingRequest
    include Azu::Request
    include JSON::Serializable::Strict

    def self.validate_empty!(input : JSON::Any) : self
      raise ApiFailure.new(422, "invalid_environment_request") unless input.as_h.empty?
      from_json("{}")
    end
  end

  struct EnvironmentCreateRequest
    include Azu::Request
    include JSON::Serializable::Strict

    getter slug : String
    getter name : String
    getter redis_url : String

    def initialize(@slug : String = "", @name : String = "", @redis_url : String = "")
    end

    validate slug, match: /\A[a-z0-9][a-z0-9-]{0,62}\z/, message: "invalid_environment_request"
    validate name, printable_name: 1..100, message: "invalid_environment_request"
    validate redis_url, required: true, message: "invalid_environment_request"

    def stripped_name : String
      @name.strip
    end

    def self.from_payload(input : JSON::Any) : self
      raise ApiFailure.new(422, "invalid_environment_request") unless (input.as_h.keys - %w[slug name redis_url]).empty?
      req = from_json(input.to_json)
      raise ApiFailure.new(422, "invalid_environment_request") unless req.valid?
      req
    rescue JSON::ParseException | TypeCastError | KeyError
      raise ApiFailure.new(422, "invalid_environment_request")
    end
  end

  struct EnvironmentRotateRequest
    include Azu::Request
    include JSON::Serializable::Strict

    getter redis_url : String?
    getter expected_revision : Int64

    def initialize(@redis_url : String? = nil, @expected_revision : Int64 = 0_i64)
    end

    def self.from_payload(input : JSON::Any) : self
      raise ApiFailure.new(422, "invalid_environment_request") unless (input.as_h.keys - %w[redis_url expected_revision]).empty?
      input["expected_revision"].as_i64
      from_json(input.to_json)
    rescue JSON::ParseException | TypeCastError | KeyError
      raise ApiFailure.new(422, "invalid_environment_request")
    end
  end

  struct EnvironmentProbeRequest
    include Azu::Request
    include JSON::Serializable::Strict

    getter redis_url : String

    def initialize(@redis_url : String = "")
    end

    validate redis_url, required: true, message: "invalid_environment_request"

    def self.from_payload(input : JSON::Any) : self
      raise ApiFailure.new(422, "invalid_environment_request") unless (input.as_h.keys - %w[redis_url]).empty?
      req = from_json(input.to_json)
      raise ApiFailure.new(422, "invalid_environment_request") unless req.valid?
      req
    rescue JSON::ParseException | TypeCastError | KeyError
      raise ApiFailure.new(422, "invalid_environment_request")
    end
  end
end
