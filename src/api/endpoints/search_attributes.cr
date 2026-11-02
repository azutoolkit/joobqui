module JoobQUI::Api::Endpoints::SearchAttributeRoutes
  # A text field that must be present: a missing, empty or mistyped one is "<name> is required", as the console has always shown.
  def self.required(raw : JSON::Any?, name : String) : String
    raw.try(&.as_s?).presence || raise Invalid.new("#{name} is required")
  end

  # `GET /api/v1/workflow-attributes`
  struct SchemaEndpoint
    include Azu::Endpoint(NoInput, Api::Json(Views::AttributeSchema))
    include Served

    get "/workflow-attributes"
    summary "The registered search attributes and their types"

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

    post "/workflow-attributes"
    require_role :admin
    summary "Register a search attribute name with its type"
    description "The type is final and a name cannot be removed. Answers 200 instead of 201 when the same name and type exist."
    success_status 201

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

    post "/workflows/:id/attributes"
    summary "Set and remove search attributes of an open run"
    description "A run that continued as new is followed to its open run; the answer names the run that changed."

    def initialize(@attributes : Resources::SearchAttributeRoutes)
    end

    def call : Api::Json(Views::AttributesChanged)
      body = upsert_request
      Api::Json.new(@attributes.upsert(params["id"], body.set, body.remove, api))
    end
  end
end
