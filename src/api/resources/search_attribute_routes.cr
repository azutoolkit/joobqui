module JoobQUI::Api::Resources
  # Search attributes: the registered names and types, registering one, and changing the attributes of an open run.
  # (Starting a run with attributes is `POST /workflows`, and searching is `GET /workflows`.) Values may be sensitive:
  # they are masked by name in every answer, and the audit rows hold names only.
  class SearchAttributeRoutes
    include JoobQPro::Workflows

    MAX_NAMES = 40 # names one upsert may touch; a run carries at most 20 anyway

    LIMITS = Views::AttributeLimits.new(SearchAttributes::MAX_PER_WORKFLOW, SearchAttributes::MAX_REGISTERED, SearchAttributes::MAX_KEYWORD_BYTES,
      SearchAttributes::MAX_CONDITIONS, SearchAttributes::MAX_SCAN)

    ITEM = OpenApi.of(Views::AttributeItem)

    def initialize(@client : Client, @presenter : WorkflowPresenter)
    end

    def routes(router : Router) : Nil
      router.get("/workflow-attributes", summary: "The registered search attributes and their types", returns: OpenApi.of(Views::AttributeSchema)) { |req| Endpoint.serve(Endpoints::SearchAttributeRoutes::SchemaEndpoint.new(self), req) }
      router.post("/workflow-attributes", role: Role::Admin, summary: "Register a search attribute name with its type", returns: ITEM, status: 201, errors: [409, 422],
        description: "The type is final and a name cannot be removed. Answers 200 instead of 201 when the same name and type exist.",
        body: OpenApi.object({"name" => {type: "string"}, "type" => {type: "string", enum: DeclaredAttributes::TYPES.keys}}, required: ["name", "type"])) { |req| Endpoint.serve(Endpoints::SearchAttributeRoutes::RegisterEndpoint.new(self), req) }
      router.post("/workflows/:id/attributes", summary: "Set and remove search attributes of an open run", returns: OpenApi.of(Views::AttributesChanged), errors: [404, 409, 422],
        description: "A run that continued as new is followed to its open run; the answer names the run that changed.",
        body: OpenApi.object({"set"    => {type: "object", description: "Registered name => value of its type"},
                              "remove" => {type: "array", items: {type: "string"}}})) { |req| Endpoint.serve(Endpoints::SearchAttributeRoutes::UpsertEndpoint.new(self), req) }
    end

    def schema : Views::AttributeSchema
      known = EngineErrors.translate { @client.visibility.schema }
      items = known.map { |name, type| item(name, type) }.sort_by!(&.name)
      Views::AttributeSchema.new(items, LIMITS)
    end

    private def item(name : String, type : AttributeType) : Views::AttributeItem
      Views::AttributeItem.new(name, type.wire, SearchAttributes::SYSTEM.has_key?(name), JobPayload.secret_key?(name))
    end

    # The item and whether it is new (a repeated registration of the same name and type answers 200, not 201).
    def register(name : String, type_text : String, req : Request) : {Views::AttributeItem, Bool}
      type = DeclaredAttributes::TYPES[type_text.downcase]? || raise Invalid.new("type must be one of #{DeclaredAttributes::TYPES.keys.join(", ")}")
      req.audit("workflow.attribute_register", Api.clean(name, 100), type.wire)
      visibility = @client.visibility
      existed = visibility.schema[name]? == type
      EngineErrors.translate { visibility.register(name, type) }
      {item(name, type), !existed}
    end

    def upsert(id : String, set_raw : JSON::Any?, remove_raw : JSON::Any?, req : Request) : Views::AttributesChanged
      set = names_values(set_raw)
      remove = names(remove_raw)
      raise Invalid.new("Send set, remove or both") if set.empty? && remove.empty?

      req.audit("workflow.attributes", Api.clean(id, 200), detail(set.keys, remove))
      run, changed = EngineErrors.translate do
        current = @client.current_run(id)
        {current, @client.visibility.upsert(current, set, remove)}
      end
      raise Conflict.new("Workflow has already finished") unless changed

      state = EngineErrors.translate { @client.describe(run) }
      Views::AttributesChanged.new(run, @presenter.attributes(state))
    end

    # `set: +total, -due` style detail: the names only.
    private def detail(set : Array(String), remove : Array(String)) : String
      parts = [] of String
      parts << "set #{set.join(", ")}" unless set.empty?
      parts << "removed #{remove.join(", ")}" unless remove.empty?
      parts.join("; ")
    end

    private def names_values(raw : JSON::Any?) : Hash(String, JSON::Any)
      return {} of String => JSON::Any if raw.nil? || raw.raw.nil?

      values = raw.as_h? || raise Invalid.new("set must be an object of name => value")
      raise Invalid.new("set names at most #{MAX_NAMES} attributes") if values.size > MAX_NAMES
      values.each_key { |name| raise Invalid.new("#{Api.clean(name, 60).inspect} is not an attribute name") unless SearchAttributes::NAME_PATTERN.matches?(name) }
      values
    end

    private def names(raw : JSON::Any?) : Array(String)
      return [] of String if raw.nil? || raw.raw.nil?

      list = raw.as_a? || raise Invalid.new("remove must be a list of names")
      raise Invalid.new("remove names at most #{MAX_NAMES} attributes") if list.size > MAX_NAMES
      list.map do |entry|
        name = entry.as_s? || raise Invalid.new("remove must be a list of names")
        raise Invalid.new("#{Api.clean(name, 60).inspect} is not an attribute name") unless SearchAttributes::NAME_PATTERN.matches?(name)
        name
      end
    end
  end
end
