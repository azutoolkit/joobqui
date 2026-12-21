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
    # What a value sealed by the library (`encrypted_property`, see `JoobQ::Encryption`) is shown as. The ciphertext is
    # never shown, and neither is it called "redacted": it is stored safely and the job can read it. Nothing here holds
    # a key, so a sealed value cannot be shown in plain text.
    SEALED = "[encrypted]"
    # `jqe1:<key id>:<base64url>` wherever it appears in text (an error message that quotes a job, say).
    SEALED_ANYWHERE = /jqe1:[a-z0-9_-]{1,16}:[A-Za-z0-9_-]{16,}/
    # What a worker records when it cannot open a job: the library's fixed wording, naming the class, the property and the
    # reason and holding no value. Shown as it is, because the masking of `field: value` below would take
    # `card_token: the sealed value is damaged` for a secret. Only exactly these shapes are exempt, so a job argument that
    # merely starts like this is still masked. joobq 0.7 may end them with their code (` [JQ-401] https://azutoolkit.org/docs/joobqui/reference/error-codes#JQ-401`, or the earlier `https://joobq.io/errors/JQ-401`).
    UNDECRYPTABLE = /\AJob payload could not be decrypted: [\w.:]{1,200}(?:: the sealed value is damaged| was sealed with key "[a-z0-9_?-]{0,16}", which is not configured| could not be opened: [a-z ,]{1,100}| is not a sealed value| is not encrypted and plain payloads are not allowed)(?: \[JQ-4\d\d\] https:\/\/(?:joobq\.io\/errors\/|azutoolkit\.org\/docs\/joobqui\/reference\/error-codes#)JQ-4\d\d)?\z/
    # A key containing any of these (any case; dashes and spaces count as underscores) has its value masked.
    # One list for every place that hides arguments by name (job payloads, schedule arguments, events).
    SECRET_KEYS = %w[password passwd pwd secret token api_key apikey authorization auth bearer cookie credential private_key dsn]

    # `key: value`, `key=value` and `"key":"value"` for a secret-looking key (up to 64 word characters either side of
    # it, so a long run of them cannot make the match quadratic). A value may start with an auth scheme, so
    # `Authorization: Bearer abc` is masked through the credential.
    private TEXT_PATTERN = /("?[\w.-]{0,64}(?:password|passwd|secret|token|api[_ -]?key|authorization|cookie|credential|private[_ -]?key)[\w.-]{0,64}"?\s{0,4}[=:]\s{0,4})("[^"]{0,2000}"|'[^']{0,2000}'|(?:(?:bearer|basic)\s{1,4})?[^\s,;&"'}\])]{1,2000})/i
    # A secret-looking key followed by an opening quote, to find a value that is cut off before its closing quote.
    private UNTERMINATED_PREFIX = /("?[\w.-]{0,64}(?:password|passwd|secret|token|api[_ -]?key|authorization|cookie|credential|private[_ -]?key)[\w.-]{0,64}"?\s{0,4}[=:]\s{0,4})(["'])/i
    # `scheme://user:password@host`
    private DSN_PATTERN = /([a-z][a-z0-9+.-]{0,32}:\/\/[^\s:\/@]{0,128}:)([^\s@\/]{1,512})(@)/i

    def self.secret_key?(key : String) : Bool
      name = key.downcase.gsub(/[-\s]/, "_")
      SECRET_KEYS.any? { |secret| name.includes?(secret) }
    end

    # The payload with the value of every secret-looking key replaced (at any depth, through arrays as well), and
    # `key=value` / `"key":"value"` patterns masked inside the text of what jobs reported about their failures.
    def self.redact(job : JSON::Any) : JSON::Any
      walk(job)
    end

    # An error message or similar free text, with the values of secret-looking `key=value` pairs masked.
    def self.redact_text(text : String) : String
      return text if UNDECRYPTABLE.matches?(text)

      # Secrets first: a sealed value after a secret-looking name is masked with it, whole. Replaced earlier, the
      # marker's closing bracket would be left behind (`token=[redacted]]`).
      masked = text.gsub(TEXT_PATTERN) do |_, match|
        value = match[2]
        quote = value[0]? == '"' ? "\"" : (value[0]? == '\'' ? "'" : "")
        "#{match[1]}#{quote}#{MASK}#{quote}"
      end
      masked = mask_unterminated(masked)
      masked.gsub(DSN_PATTERN) { |_, match| "#{match[1]}#{MASK}#{match[3]}" }.gsub(SEALED_ANYWHERE, SEALED)
    end

    # Text shortened to a length, or a message that stops mid-value, can end inside a quoted secret. A quote that opens the
    # value of a secret-looking key and is never closed makes the rest of the text the value: it is masked, whatever its length.
    private def self.mask_unterminated(text : String) : String
      from = 0
      while found = UNTERMINATED_PREFIX.match(text, from)
        tail = found.end(0)
        return "#{text[0, tail]}#{MASK}" if text.index(found[2], tail).nil?

        from = tail
      end
      text
    end

    def self.redact_text(text : String?) : String?
      text.try { |t| redact_text(t) }
    end

    private def self.sealed?(value : JSON::Any) : Bool
      value.as_s?.try { |text| JoobQ::Encryption.sealed?(text) } || false
    end

    private def self.walk(value : JSON::Any) : JSON::Any
      case raw = value.raw
      when Hash
        JSON::Any.new(raw.each_with_object({} of String => JSON::Any) do |(key, child), masked|
          masked[key] = sealed?(child) ? JSON::Any.new(SEALED) : (secret_key?(key) ? JSON::Any.new(MASK) : walk(child))
        end)
      when Array
        JSON::Any.new(raw.map { |child| walk(child) })
      when String
        JSON::Any.new(redact_text(raw)) # error texts, and the raw copy of an unparseable job (`original_job_data`)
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
