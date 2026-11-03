module JoobQUI::Api::Endpoints::WorkflowBody
  # A call whose body is optional or carries fields that are checked by the action itself: it must be a JSON object (or
  # empty), nothing more. The fields are read from `raw_body`, as the actions have always read them.
  struct OptionalBody
    include Contract
  end

  # A body with a required, non-blank `name` (the name of a workflow, a signal or a query).
  struct NamedRequest
    include Contract

    getter name : String

    def initialize(@name : String)
    end

    validate name, match: /\S/, message: "name is required"
  end

  # The body of the call as the legacy actions read it (`Api::Request#object`): by now `Served` has made sure it is a JSON
  # object, and Azu has parsed its own copy, which it keeps as `params.json`.
  module RawBody
    private def raw_body : Hash(String, JSON::Any)
      text = params.json
      return {} of String => JSON::Any if text.nil? || text.blank?

      JSON.parse(text).as_h
    end

    private def optional_string(key : String) : String?
      raw_body[key]?.try(&.as_s?).presence
    end

    # A boolean field: false when absent or null, a 422 naming the field when it is anything but a boolean.
    private def optional_flag(key : String) : Bool
      value = raw_body[key]?
      return false if value.nil? || value.raw.nil?

      Api.bool_value(value, key)
    end
  end
end
