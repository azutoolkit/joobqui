module JoobQUI::Api
  # A request contract for `/api/v1`: an `Azu::Request` whose rule failures are `Api::Invalid` (the first message, as the
  # console has always shown one), so Azu writes them as the error envelope. Declare optional fields as nilable; a field
  # that must be present is non-nilable (a missing or mistyped one is reported by `Served`, in the console's words).
  # One `validate` per field: a second replaces the first.
  module Contract
    macro included
      include Azu::Request

      def errors
        found = previous_def
        raise ::JoobQUI::Api::Invalid.new(found.first.message) unless found.empty?
        found
      end
    end

    # What is wrong with a body that does not fit the contract `T`, worded by the type the field was meant to have.
    def self.problem(contract : T.class, error : JSON::SerializableError) : String forall T
      name = error.attribute
      {% begin %}
        case name
        {% for field in T.instance_vars %}
          {% type = field.type.union_types.reject { |t| t == Nil }.first %}
          when {{ field.name.stringify }}
            {% if type <= Bool %}"#{name} must be true or false"
            {% elsif type <= Int %}"#{name} must be a whole number"
            {% elsif type <= Float %}"#{name} must be a number"
            {% elsif type <= String %}"#{name} is required"
            {% else %}"#{name} is invalid"
            {% end %}
        {% end %}
        else "Request body is invalid"
        end
      {% end %}
    end

    # The body as text: at most MAX_BODY_BYTES, a JSON object (an empty body is `{}`).
    def self.read_body(context : HTTP::Server::Context) : String
      io = context.request.body
      text = io ? String.build { |s| IO.copy(IO::Sized.new(io, MAX_BODY_BYTES + 1), s) } : ""
      raise PayloadTooLarge.new(MAX_BODY_BYTES) if text.bytesize > MAX_BODY_BYTES

      return "{}" if text.blank?

      parsed = JSON.parse(text)
      return "{}" if parsed.raw.nil? # a literal null has always counted as an empty object
      raise Invalid.new("Request body must be a JSON object") unless parsed.as_h?
      text
    rescue JSON::ParseException
      raise Invalid.new("Request body is not valid JSON")
    end
  end

  # What an `/api/v1` endpoint includes after `Azu::Endpoint(Request, Response)`. Before Azu parses anything it makes the
  # body safe to parse (size, JSON, field types, in the console's words) and hands Azu the same body again; and it gives
  # the endpoint the call's `Api::Request` (principal, audit note, path parameters).
  module Served
    # Runs before the body is read, so a lookup that answers 404 comes before any 422 about the body.
    def precheck(context : HTTP::Server::Context) : Nil
    end

    def call(context : HTTP::Server::Context)
      precheck(context)
      {% begin %}
        {% contract = @type.ancestors.find { |a| a.name(generic_args: false) == "Azu::Endpoint" }.type_vars[0].resolve %}
        {% if contract <= ::JoobQUI::Api::Contract %}
          text = ::JoobQUI::Api::Contract.read_body(context)
          begin
            {{ contract }}.from_json(text)
          rescue error : JSON::SerializableError
            raise ::JoobQUI::Api::Invalid.new(::JoobQUI::Api::Contract.problem({{ contract }}, error))
          end
          context.request.body = IO::Memory.new(text)
          context.request.headers["Content-Type"] = "application/json"
        {% else %}
          context.request.body = nil # a call that reads no body ignores one
        {% end %}
      {% end %}
      super
    end

    private def api : ::JoobQUI::Api::Request
      context.joobqui_api_request || raise "not served through Api::Endpoint.serve"
    end
  end
end

class HTTP::Server::Context
  property joobqui_api_request : JoobQUI::Api::Request?
end
