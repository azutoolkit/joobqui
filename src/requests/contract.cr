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

    # Nothing may follow the value: `{} x` and `{}{}` are not one document.
    private def self.end_of(pull : JSON::PullParser) : Nil
      raise JSON::ParseException.new("unexpected data after the document", 0, 0) unless pull.kind.eof?
    end

    # The body as text: at most MAX_BODY_BYTES, a JSON object (an empty body is `{}`).
    def self.read_body(context : HTTP::Server::Context) : String
      io = context.request.body
      text = io ? String.build { |s| IO.copy(IO::Sized.new(io, MAX_BODY_BYTES + 1), s) } : ""
      raise PayloadTooLarge.new(MAX_BODY_BYTES) if text.bytesize > MAX_BODY_BYTES

      return "{}" if text.blank?

      check_object(text)
    rescue JSON::ParseException
      raise Invalid.new("Request body is not valid JSON")
    end

    # Checks the text is one JSON object and nothing else, without building the document: a literal null has always
    # counted as an empty object. The fields are read later, by the contract.
    private def self.check_object(text : String) : String
      pull = JSON::PullParser.new(text)
      case pull.kind
      when .null?
        pull.read_null
        end_of(pull)
        "{}"
      when .begin_object?
        pull.skip
        end_of(pull)
        text
      else
        pull.skip
        end_of(pull)
        raise Invalid.new("Request body must be a JSON object")
      end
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
      ::JoobQUI::Api::Calls.open(context)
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
          context.joobqui_api_request.try(&.raw_json=(text))
          context.request.body = IO::Memory.new(text)
          context.request.headers["Content-Type"] = "application/json"
        {% else %}
          context.request.body = nil # a call that reads no body ignores one
        {% end %}
      {% end %}
      served = super
      # Azu renders an error the action raised on the spot. Here an action raises and the handler chain renders (it also
      # records the audit row and the metrics), so the error comes back out once Azu's own handling is done.
      if raised = context.joobqui_raised
        context.joobqui_raised = nil
        raise raised
      end
      served
    end

    # Stops Azu rendering an `Api::Error` the action raised: it is kept on the context and raised again by `call`.
    private def execute_action(context : HTTP::Server::Context) : Nil
      super
    rescue error : ::JoobQUI::Api::Error
      context.joobqui_raised = error
      raise Azu::Endpoint::Halt.new
    end

    private def api : ::JoobQUI::Api::Request
      context.joobqui_api_request || raise "not served through Api::Calls.open"
    end
  end
end

module JoobQUI::Api
  # Opens the action's `Api::Request` (path parameters, caller, audit callback) when an endpoint is served.
  module Calls
    def self.open(context : HTTP::Server::Context) : Request
      context.joobqui_api_request.try { |opened| return opened } # a direct caller (a spec) opened it already
      request = Request.new(context, context.request.path_params)
      Handler.principal(context).try { |principal| request.principal = principal }
      context.joobqui_audit.try { |recorder| request.intent = recorder.intent_for(context) }
      context.joobqui_api_request = request
      request
    end
  end
end

class HTTP::Server::Context
  property joobqui_api_request : JoobQUI::Api::Request?
  property joobqui_raised : JoobQUI::Api::Error?
end
