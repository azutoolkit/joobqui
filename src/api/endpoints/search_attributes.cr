module JoobQUI::Api::Endpoints::SearchAttributeRoutes
  # A text field that must be present: a missing, empty or mistyped one is "<name> is required", as the console has always shown.
  def self.required(raw : JSON::Any?, name : String) : String
    raw.try(&.as_s?).presence || raise Invalid.new("#{name} is required")
  end

  # `GET /api/v1/workflow-attributes`
  struct SchemaEndpoint
    include Azu::Endpoint(NoInput, Api::Json(Views::AttributeSchema))
    include Served

    def initialize(@attributes : Resources::SearchAttributeRoutes)
    end

    def call : Api::Json(Views::AttributeSchema)
      Api::Json.new(@attributes.schema)
    end
  end

  struct RegisterRequest
    include Contract

    @[URI::Params::Field(ignore: true)]
    getter name : JSON::Any?
    @[URI::Params::Field(ignore: true)]
    getter type : JSON::Any?

    def initialize(@name : JSON::Any? = nil, @type : JSON::Any? = nil)
    end
  end

  # `POST /api/v1/workflow-attributes`: 201 for a new name, 200 when the same name and type already exist.
  struct RegisterEndpoint
    include Azu::Endpoint(RegisterRequest, Api::Json(Views::AttributeItem))
    include Served

    def initialize(@attributes : Resources::SearchAttributeRoutes)
    end

    def call : Api::Json(Views::AttributeItem)
      body = register_request
      name = SearchAttributeRoutes.required(body.name, "name")
      type = SearchAttributeRoutes.required(body.type, "type")
      item, created = @attributes.register(name, type, api)
      Api::Json.new(item, created ? 201 : 200)
    end
  end

  struct UpsertRequest
    include Contract

    @[URI::Params::Field(ignore: true)]
    getter set : JSON::Any?
    @[URI::Params::Field(ignore: true)]
    getter remove : JSON::Any?

    def initialize(@set : JSON::Any? = nil, @remove : JSON::Any? = nil)
    end
  end

  # `POST /api/v1/workflows/:id/attributes`
  struct UpsertEndpoint
    include Azu::Endpoint(UpsertRequest, Api::Json(Views::AttributesChanged))
    include Served

    def initialize(@attributes : Resources::SearchAttributeRoutes)
    end

    def call : Api::Json(Views::AttributesChanged)
      body = upsert_request
      Api::Json.new(@attributes.upsert(params["id"], body.set, body.remove, api))
    end
  end
end
