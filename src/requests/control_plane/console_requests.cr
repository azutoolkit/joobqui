module JoobQUI::ControlPlane
  struct ConsoleSessionOpenRequest
    include Azu::Request
    include JSON::Serializable::Strict
  end

  struct ConsoleRequest
    include Azu::Request
    include JSON::Serializable::Strict

    @[JSON::Field(ignore: true)]
    getter offset : Int32 = 0
    @[JSON::Field(ignore: true)]
    getter environment : String? = nil

    def initialize(@offset : Int32 = 0, @environment : String? = nil)
    end

    validate offset, in: 0..100_000, message: "invalid_offset"

    def environment_uuid : UUID?
      @environment.try { |id| UUID.new(id) }
    end

    def self.parse_session_open!(context : HTTP::Server::Context, pre_read : String? = nil) : self
      raw = pre_read || context.request.body.try(&.gets_to_end) || raise ApiFailure.new(422, "invalid_session_request")
      raise ApiFailure.new(422, "invalid_session_request") unless JSON.parse(raw).as_h.empty?
      from_json(raw)
    rescue JSON::ParseException | TypeCastError
      raise ApiFailure.new(422, "invalid_session_request")
    end

    def self.from_list_query(query : URI::Params) : self
      parsed_offset = (query["offset"]? || "0").to_i? || raise ApiFailure.new(422, "invalid_offset")
      req = new(offset: parsed_offset, environment: query["environment"]?)
      raise ApiFailure.new(422, "invalid_offset") unless req.valid?
      req
    end
  end
end
