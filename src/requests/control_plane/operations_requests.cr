module JoobQUI::ControlPlane
  struct EmptyOperationRequest
    include Azu::Request
    include JSON::Serializable::Strict
  end

  struct TenantOperationsRequest
    include Azu::Request

    getter offset : Int32 = 0
    getter queue : String = ""
    getter state : String = "waiting"
    getter id : String = ""

    def initialize(
      @offset : Int32 = 0,
      @queue : String = "",
      @state : String = "waiting",
      @id : String = "",
    )
    end

    validate offset, in: 0..100_000, message: "invalid_page"
    validate queue, match: /\A(?:[A-Za-z0-9_.:-]{1,100})?\z/, message: "invalid_queue"
    validate state, in: %w[waiting processing delayed], message: "invalid_state"
    validate id, match: /\A(?:[A-Za-z0-9_.:-]{1,200})?\z/, message: "invalid_identifier"

    def self.from_query_params(resource : String, query : URI::Params) : self
      raw_offset = query["offset"]? || "0"
      raise ApiFailure.new(422, "invalid_page") unless /\A[0-9]{1,6}\z/.matches?(raw_offset)
      req = new(
        offset: raw_offset.to_i,
        queue: query["queue"]?.to_s,
        state: query["state"]? || "waiting",
        id: query["id"]?.to_s,
      )
      if err = req.errors.first?
        raise ApiFailure.new(422, err.message || "invalid_page")
      end
      raise ApiFailure.new(422, "invalid_identifier") if resource == "workflow-builds" && !req.id.empty? && !/\A[0-9]{1,20}\z/.matches?(req.id)
      req
    end
  end

  struct RedriveRequest
    include Azu::Request
    include JSON::Serializable::Strict

    getter position : Int32 = 0
    getter revision : String = ""

    def initialize(@position : Int32 = 0, @revision : String = "")
    end

    validate position, in: 0..100_000, message: "invalid_redrive_request"
    validate revision, match: /\A[0-9a-f]{40}\z/, message: "invalid_redrive_request"

    def self.from_payload(body : JSON::Any) : self
      raise ApiFailure.new(422, "invalid_redrive_request") unless body.as_h.keys.sort == %w[position revision]
      body["position"].as_i
      req = from_json(body.to_json)
      raise ApiFailure.new(422, "invalid_redrive_request") unless req.valid?
      req
    rescue ex : ApiFailure
      raise ex
    rescue JSON::ParseException | TypeCastError | KeyError
      raise ApiFailure.new(422, "invalid_redrive_request")
    end
  end
end
