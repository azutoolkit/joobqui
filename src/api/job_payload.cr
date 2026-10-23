require "json"

module JoobQUI::Api
  # What the console shows of a job's stored JSON. `redact` and `redact_text` are the one place to change what is
  # hidden: everything that returns or exports a payload or an error goes through them (jobs, lookups, dead letters
  # and their exports). The default is to show payloads but mask values whose key names look like secrets.
  module JobPayload
    # A payload larger than this is not returned whole; see `shown`.
    MAX_BYTES = 16_384
    # In a shortened payload, top-level values bigger than this are replaced by a note of their size.
    FIELD_BYTES = 512

    MASK = "[redacted]"
    # A key containing any of these (any case; dashes and spaces count as underscores) has its value masked.
    SECRET_KEYS = %w[password passwd secret token api_key apikey authorization cookie credential private_key]

    private TEXT_PATTERN = /("?[\w.-]*(?:password|passwd|secret|token|api[_ -]?key|authorization|cookie|credential|private[_ -]?key)[\w.-]*"?\s*[=:]\s*)("[^"]*"|'[^']*'|[^\s,;&"'}\])]+)/i

    def self.secret_key?(key : String) : Bool
      name = key.downcase.gsub(/[-\s]/, "_")
      SECRET_KEYS.any? { |secret| name.includes?(secret) }
    end

    # The payload with the value of every secret-looking key replaced (at any depth, through arrays as well), and
    # `key=value` / `"key":"value"` patterns masked inside the text of what jobs reported about their failures.
    def self.redact(job : JSON::Any) : JSON::Any
      walk(job, false)
    end

    # An error message or similar free text, with the values of secret-looking `key=value` pairs masked.
    def self.redact_text(text : String) : String
      text.gsub(TEXT_PATTERN) do |_, match|
        value = match[2]
        quote = value[0]? == '"' ? "\"" : (value[0]? == '\'' ? "'" : "")
        "#{match[1]}#{quote}#{MASK}#{quote}"
      end
    end

    def self.redact_text(text : String?) : String?
      text.try { |t| redact_text(t) }
    end

    private def self.walk(value : JSON::Any, in_error : Bool) : JSON::Any
      case raw = value.raw
      when Hash
        JSON::Any.new(raw.each_with_object({} of String => JSON::Any) do |(key, child), masked|
          masked[key] = secret_key?(key) ? JSON::Any.new(MASK) : walk(child, in_error || key == "error")
        end)
      when Array
        JSON::Any.new(raw.map { |child| walk(child, in_error) })
      when String
        in_error ? JSON::Any.new(redact_text(raw)) : value
      else
        value
      end
    end

    # The payload to return for a job of `size` stored bytes, and whether it was shortened.
    def self.shown(job : JSON::Any, size : Int32) : {JSON::Any, Bool}
      job = redact(job)
      return {job, false} if size <= MAX_BYTES

      fields = job.as_h?
      return {JSON::Any.new("[#{size} bytes omitted]"), true} unless fields

      short = fields.transform_values do |value|
        bytes = value.to_json.bytesize
        bytes <= FIELD_BYTES ? value : JSON::Any.new("[#{bytes} bytes omitted]")
      end
      {JSON::Any.new(short), true}
    end
  end
end
