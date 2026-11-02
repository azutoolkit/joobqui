module JoobQUI::Api::Endpoints
  # Request bodies that the console's admin and alert calls have always read leniently: a field of the wrong type is the
  # same as a missing one, and the call says which, in its own order, once the lookups before it have passed. A contract
  # built with `AdminBody.fields` keeps each named field as the JSON the caller sent (`nil` when absent or null) and
  # remembers which keys were present (`<name>_present?`), so "absent" and "null" can still be told apart.
  module AdminBody
    macro fields(*names)
      {% for name in names %}
        @[JSON::Field(presence: true)]
        @[URI::Params::Field(ignore: true)] # a JSON body only: there is no form encoding of a JSON value
        getter {{ name.id }} : JSON::Any?

        @[JSON::Field(ignore: true)]
        @[URI::Params::Field(ignore: true)]
        getter? {{ name.id }}_present : Bool = false
      {% end %}

      def initialize({% for name in names %}@{{ name.id }} : JSON::Any? = nil, {% end %})
      end

      # The body as a hash of the keys it carried (`null` kept as a value), for code that reads an object.
      def object : Hash(String, JSON::Any)
        body = {} of String => JSON::Any
        {% for name in names %}
          body[{{ name.id.stringify }}] = @{{ name.id }} || JSON::Any.new(nil) if {{ name.id }}_present?
        {% end %}
        body
      end
    end

    # A string field the way `Request#string` read it: present, a string, and not blank.
    def self.string(value : JSON::Any?, name : String) : String
      value.try(&.as_s?).presence || raise Invalid.new("#{name} is required")
    end
  end
end
