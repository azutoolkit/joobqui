require "azu"
require "./auth_requests"

module JoobQUI::ControlPlane
  struct JobRequest
    include Azu::Request
    include JSON::Serializable::Strict

    RESERVED_PAYLOAD_FIELDS = %w[jid queue retries max_retries expires status error]

    getter job_type : String
    getter queue : String
    @[URI::Params::Field(ignore: true)]
    getter payload : Hash(String, JSON::Any) = {} of String => JSON::Any

    def initialize(
      @job_type : String = "",
      @queue : String = "",
      @payload : Hash(String, JSON::Any) = {} of String => JSON::Any,
    )
    end

    validate job_type, match: /\A[A-Za-z][A-Za-z0-9_:]{0,199}\z/, message: "invalid_job_type"
    validate payload, no_reserved_keys: RESERVED_PAYLOAD_FIELDS, message: "reserved_payload_field"

    def self.from_payload(body : JSON::Any) : self
      object = body.as_h? || raise ApiFailure.new(422, "invalid_job_request")
      raise ApiFailure.new(422, "invalid_job_request") unless object.keys.sort == %w[job_type payload queue]
      req = from_json(body.to_json)
      if err = req.errors.first?
        raise ApiFailure.new(422, err.message || "invalid_job_request")
      end
      req
    rescue ex : ApiFailure
      raise ex
    rescue JSON::ParseException | TypeCastError | KeyError
      raise ApiFailure.new(422, "invalid_job_request")
    end
  end
end
