require "json"

module JoobQUI::Api
  # The pieces of the OpenAPI description that routes carry: what a route says about itself (`Doc`) and the JSON Schema
  # of its bodies. Schemas of the wire shapes (`Views`, anything `JSON::Serializable`) are derived from their types, so a
  # field added to a view reaches the description by itself; the few request bodies are written next to their resource.
  # The document itself is assembled from the router in `OpenApi::Document`.
  module OpenApi
    # Collects the named schemas (`components.schemas`) that the schemas of one document refer to.
    class Components
      getter schemas = {} of String => JSON::Any
      # Full Crystal type name -> component name, so two types never share a name.
      @names = {} of String => String

      # The schema of a type: a `$ref` for a struct (its schema is registered), inline for the rest.
      def of(type : T.class) : JSON::Any forall T
        {% if T.union? %}
          members = [] of JSON::Any
          {% for member in T.union_types %}
            members << of({{ member }})
          {% end %}
          members.size == 1 ? members.first : JSON.parse({anyOf: members}.to_json)
        {% elsif T == Nil %}
          JSON.parse(%({"type":"null"}))
        {% elsif T == Bool %}
          JSON.parse(%({"type":"boolean"}))
        {% elsif T == String %}
          JSON.parse(%({"type":"string"}))
        {% elsif T == JSON::Any %}
          JSON.parse(%({"description":"Any JSON value"}))
        {% elsif T <= Int64 || T <= UInt64 %}
          JSON.parse(%({"type":"integer","format":"int64"}))
        {% elsif T <= Int %}
          JSON.parse(%({"type":"integer","format":"int32"}))
        {% elsif T <= Float %}
          JSON.parse(%({"type":"number"}))
        {% elsif T <= Enum %}
          JSON.parse(%({"type":"string"}))
        {% elsif T.name.starts_with?("Array(") %}
          JSON.parse({type: "array", items: of({{ T.type_vars[0] }})}.to_json)
        {% elsif T.name.starts_with?("Hash(") %}
          JSON.parse({type: "object", additionalProperties: of({{ T.type_vars[1] }})}.to_json)
        {% elsif T < JSON::Serializable %}
          reference({{ T }}, {{ T.name.stringify }}) do
            {% opts = T.annotation(JSON::Serializable::Options) %}
            {% emit_nulls = opts && opts[:emit_nulls] %}
            properties = {} of String => JSON::Any
            required = [] of String
            {% for ivar in T.instance_vars %}
              properties[{{ ivar.name.stringify }}] = of({{ ivar.type }})
              {% if !ivar.type.nilable? || emit_nulls %}
                required << {{ ivar.name.stringify }}
              {% end %}
            {% end %}
            JSON.parse({type: "object", properties: properties, required: required, additionalProperties: false}.to_json)
          end
        {% else %}
          JSON.parse("{}")
        {% end %}
      end

      private def reference(type : T.class, full : String, & : -> JSON::Any) : JSON::Any forall T
        name = @names[full]? || begin
          short = Components.short(full)
          short = "#{short}#{@names.size}" if @names.values.includes?(short)
          @names[full] = short
          @schemas[short] = JSON.parse("{}") # in place before its fields are read: a type that refers to itself ends
          @schemas[short] = yield
          short
        end
        JSON.parse(%({"$ref":"#/components/schemas/#{name}"}))
      end

      # `JoobQUI::Api::Views::Page(JoobQUI::Api::Views::Queue)` -> `PageOfQueue`.
      def self.short(full : String) : String
        full.gsub(/(?:[A-Za-z_]\w*::)+/, "").gsub(/[(,]\s*/, "Of").gsub(/[)\s]/, "")
      end

      # A schema written by hand, registered under a name the document can refer to.
      def named(name : String, schema : JSON::Any) : JSON::Any
        @schemas[name] ||= schema
        JSON.parse(%({"$ref":"#/components/schemas/#{name}"}))
      end
    end

    # A schema that is built when the document is: it may register components.
    struct Schema
      def initialize(@build : Components -> JSON::Any)
      end

      def build(components : Components) : JSON::Any
        @build.call(components)
      end
    end

    # The schema of a type, derived from its fields: `OpenApi.of(Views::Page(Views::Queue))`.
    macro of(type)
      ::JoobQUI::Api::OpenApi::Schema.new(->(components : ::JoobQUI::Api::OpenApi::Components) { components.of({{ type }}) })
    end

    # A schema written by hand, as a named tuple or hash that serializes to JSON Schema.
    def self.raw(schema) : Schema
      parsed = JSON.parse(schema.to_json)
      Schema.new(->(_components : Components) { parsed })
    end

    # An object schema for a request body: `OpenApi.object({"name" => {type: "string"}}, required: ["name"])`.
    def self.object(properties, required : Array(String) = [] of String, description : String? = nil) : Schema
      shape = {type: "object", properties: properties, required: required, additionalProperties: false}
      raw(description ? shape.merge({description: description}) : shape)
    end

    # What a route says about itself. `body` and `returns` are the JSON bodies; `query` names the query parameters
    # (name -> what it does); `errors` lists failures beyond the usual ones that this route can answer.
    record Doc, summary : String? = nil, tag : String? = nil, description : String? = nil, body : Schema? = nil,
      returns : Schema? = nil, status : Int32? = nil, query : Hash(String, String)? = nil, errors : Array(Int32) = [] of Int32
  end
end
