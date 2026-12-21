module JoobQUI::Api
  # The JQ code of each API error code (`unauthenticated` => `JQ-801`; JQ-8xx, then JQ-8xxx once JQ-800..899 was
  # full), from errors/codes.json, the one registry of error codes. Codes are looked up whole, never by their digits. The file is read when the program is compiled, so the binary needs no copy of it. The error envelope
  # carries the JQ code and its documentation address after `code` (`jq_code`, `docs_url`); a code the registry does not
  # name keeps the envelope as it was.
  module ErrorCodes
    REGISTRY = {{ read_file("#{__DIR__}/../../../errors/codes.json") }}
    DOCS     = "https://azutoolkit.org/docs/joobqui/reference/error-codes#"

    # api_code => JQ code, for the entries that have an `api_code`. A constant: built once, on first use.
    BY_API_CODE = JSON.parse(REGISTRY)["codes"].as_a.each_with_object({} of String => String) do |entry, map|
      entry["api_code"]?.try { |api_code| map[api_code.as_s] = entry["code"].as_s }
    end

    def self.jq(code : String) : String?
      BY_API_CODE[code]?
    end

    def self.docs_url(jq : String) : String
      DOCS + jq
    end

    # Writes `jq_code` and `docs_url` for `code` into the error object being built, when the registry maps it.
    def self.write(json : JSON::Builder, code : String) : Nil
      jq = jq(code) || return
      json.field "jq_code", jq
      json.field "docs_url", docs_url(jq)
    end

    # The two keys as an OpenAPI description of the error object's properties (both optional).
    def self.properties : Azu::OpenAPI::Map
      Azu::OpenAPI::Map{
        "jq_code"  => Azu::OpenAPI::Map{"type" => "string", "description" => "The code's JQ-8xx or JQ-8xxx entry in the error registry, when it has one"},
        "docs_url" => Azu::OpenAPI::Map{"type" => "string", "description" => "Where the JQ code is documented: https://azutoolkit.org/docs/joobqui/reference/error-codes#<jq_code>"},
      }
    end

    # Adds `jq_code` and `docs_url` to the error envelope a generated document describes (Azu's `Azu.ErrorEnvelope`).
    def self.describe!(root : Azu::OpenAPI::Map) : Nil
      envelope = root["components"]?.as?(Azu::OpenAPI::Map).try(&.["schemas"]?.as?(Azu::OpenAPI::Map)).try(&.["Azu.ErrorEnvelope"]?.as?(Azu::OpenAPI::Map)) || return
      error = envelope["properties"]?.as?(Azu::OpenAPI::Map).try(&.["error"]?.as?(Azu::OpenAPI::Map)) || envelope
      error["properties"].as(Azu::OpenAPI::Map).merge!(properties)
    end
  end
end

class Azu::ErrorEnvelopeConfiguration
  # Whether the envelope names the JQ code of its `code` (`Api::ErrorCodes`). The API's configuration turns it on; any
  # other configuration keeps Azu's envelope as it is.
  property? jq_codes : Bool = false
end

class Azu::Response::Error
  # Azu's envelope, with `jq_code` and `docs_url` after `code` when the configuration asks for them and the registry
  # maps the code. Azu builds the envelope; this only adds the two keys, so its shape follows Azu's settings.
  def envelope_json(http_context : HTTP::Server::Context? = nil) : String
    rendered = previous_def
    envelope = Azu.current_config.error_envelope
    return rendered unless envelope.jq_codes? && JoobQUI::Api::ErrorCodes.jq(code)

    document = JSON.parse(rendered).as_h
    JSON.build do |json|
      if wrapper = envelope.wrapper_key
        json.object { json.field(wrapper) { jq_tagged(json, document[wrapper].as_h) } }
      else
        jq_tagged(json, document)
      end
    end
  end

  private def jq_tagged(json : JSON::Builder, fields : Hash(String, JSON::Any)) : Nil
    json.object do
      fields.each do |key, value|
        json.field(key) { value.to_json(json) }
        JoobQUI::Api::ErrorCodes.write(json, code) if key == "code"
      end
    end
  end
end
