module JoobQUI::Api::Resources
  # Reads the attribute conditions of `GET /workflows` (`eq=name:value`, `prefix=name:text`, `range=name:min..max`,
  # each repeatable) into the engine's filter. A value is read by the type the attribute was registered with, so the
  # console sends text only. A name that looks secret cannot be searched: a filter on it would tell a viewer whether
  # a guess is right, which is exactly what the masking of its values is for.
  class WorkflowSearch
    include JoobQPro::Workflows

    OPS       = %w[eq prefix range]
    MAX_PARAM = 400

    def initialize(@visibility : Visibility)
    end

    # True when the request asks for a search by attribute.
    def self.requested?(req : Request) : Bool
      OPS.any? { |op| req.query.has_key?(op) }
    end

    def filter(req : Request, status : WorkflowStatus?, workflow : String?) : JoobQPro::Workflows::Filter
      read(req, status, workflow)
    rescue ex : ArgumentError
      raise Invalid.new(Api.clean(JobPayload.redact_text(Api.engine_message(ex)), 300))
    end

    private def read(req : Request, status : WorkflowStatus?, workflow : String?) : JoobQPro::Workflows::Filter
      known = @visibility.schema
      found = JoobQPro::Workflows::Filter.new
      found.status(status) if status
      found.workflow(workflow) if workflow
      req.query.fetch_all("eq").each do |text|
        name, raw = split(text, "eq")
        found.eq(name, scalar(name, type(known, name), raw))
      end
      req.query.fetch_all("prefix").each do |text|
        name, raw = split(text, "prefix")
        type(known, name)
        raise Invalid.new("prefix needs some text: prefix=#{name}:text") if raw.empty?
        found.prefix(name, raw)
      end
      req.query.fetch_all("range").each do |text|
        name, raw = split(text, "range")
        type = type(known, name)
        low, gap, high = raw.partition("..")
        raise Invalid.new("range is name:min..max, either end may be left out") if gap.empty? || (low.empty? && high.empty?)
        found.range(name, low.empty? ? nil : scalar(name, type, low), high.empty? ? nil : scalar(name, type, high))
      end
      found
    end

    private def split(text : String, op : String) : {String, String}
      raise Invalid.new("#{op} is too long") if text.bytesize > MAX_PARAM

      name, colon, raw = text.partition(':')
      raise Invalid.new("#{op} is name:value (#{op}=customer:acme)") if colon.empty? || !SearchAttributes::NAME_PATTERN.matches?(name)

      {name, raw}
    end

    private def type(schema : Hash(String, AttributeType), name : String) : AttributeType
      raise Invalid.new("Search attribute #{name} is masked and cannot be searched") if JobPayload.secret_key?(name)

      schema[name]? || raise Invalid.new("Search attribute #{name} is not registered")
    end

    private def scalar(name : String, type : AttributeType, raw : String) : JoobQPro::Workflows::Filter::Scalar
      case type
      in .keyword?
        raw
      in .int?
        raw.to_i64? || bad(name, type, raw)
      in .float?
        raw.to_f? || bad(name, type, raw)
      in .bool?
        {"true" => true, "false" => false}[raw.downcase]? || bad(name, type, raw)
      in .time?
        raw.to_i64? || (Time.parse_rfc3339(raw) rescue bad(name, type, raw))
      end
    end

    private def bad(name : String, type : AttributeType, raw : String) : NoReturn
      raise Invalid.new("#{name} is a #{type.wire}; #{Api.clean(raw, 60).inspect} does not fit")
    end
  end
end
