require "json"

module JoobQUI::Api::OpenApi
  # The OpenAPI 3.1 description of `/api/v1`, assembled from the router's own route table: a route that is registered is
  # described, and one that is not, is not, so the description cannot drift from the code.
  class Document
    VERSION       = "3.1.0"
    COOKIE        = "joobqui.session"
    INTEGER_QUERY = %w[limit after_seq]

    # Section names for the first path segment; any other segment is capitalized as it is.
    TAGS = {
      "capabilities" => "Capabilities", "session" => "Session", "accounts" => "Accounts", "queues" => "Queues",
      "dlq" => "Dead letters", "workers" => "Workers", "jobs" => "Jobs", "export" => "Exports",
      "telemetry" => "Telemetry", "schedules" => "Schedules", "workflows" => "Workflows", "audit" => "Audit",
      "tokens" => "Tokens", "users" => "Users", "openapi.json" => "Capabilities",
      "workflow-attributes" => "Workflow attributes", "workflow-schedules" => "Workflow schedules", "workflow-scheduler" => "Workflow schedules",
      "workflow-retention" => "Workflows",
    }

    # Error statuses the API answers, by the name of their reusable response.
    ERRORS = {
      401 => {"Unauthenticated", "No valid credentials were sent."},
      403 => {"Forbidden", "The caller's role is too low, or the X-Requested-With header is missing on a call made with the session cookie."},
      404 => {"NotFound", "The thing asked for does not exist."},
      409 => {"Conflict", "The thing is in a state that does not allow this."},
      422 => {"Invalid", "The request is not acceptable: a missing or malformed field."},
      429 => {"TooManyRequests", "Too many attempts; see the Retry-After header."},
      503 => {"Unavailable", "The data store (or the audit log) is not answering."},
    }

    def initialize(@entries : Array(Router::Entry), @version : String, @public : Array(String) = [] of String)
    end

    def build : JSON::Any
      components = Components.new
      paths = {} of String => Hash(String, JSON::Any)
      @entries.each do |entry|
        (paths[template(entry.pattern)] ||= {} of String => JSON::Any)[entry.method.downcase] = operation(entry, components)
      end
      error_schema(components)

      JSON.parse({
        openapi: VERSION,
        info:    {
          title: "JoobQUI API", version: @version,
          description: "The API behind the JoobQUI console. Authenticate with a bearer token, or with the session cookie plus the X-Requested-With header. Errors are always {\"error\": {code, message, details, request_id}}.",
        },
        servers:    [{url: "/api/v1"}],
        tags:       tags.map { |name| {name: name} },
        paths:      paths,
        components: {
          schemas:         components.schemas,
          responses:       error_responses,
          securitySchemes: security_schemes,
        },
      }.to_json)
    end

    # `/queues/:name/pause` -> `/queues/{name}/pause`.
    def template(pattern : String) : String
      pattern.split('/').map { |part| part.starts_with?(':') ? "{#{part[1..]}}" : part }.join('/')
    end

    def self.parameters(pattern : String) : Array(String)
      pattern.split('/').select(&.starts_with?(':')).map { |part| part[1..] }
    end

    def tag(entry : Router::Entry) : String
      entry.doc.tag || begin
        first = entry.pattern.split('/', remove_empty: true).first? || ""
        TAGS[first]? || first.capitalize
      end
    end

    private def tags : Array(String)
      @entries.map { |entry| tag(entry) }.uniq!
    end

    def operation_id(entry : Router::Entry) : String
      words = entry.pattern.split('/', remove_empty: true).map do |part|
        (part.starts_with?(':') ? "by-#{part[1..]}" : part).split(/[^A-Za-z0-9]+/, remove_empty: true).map(&.capitalize).join
      end
      entry.method.downcase + words.join
    end

    private def operation(entry : Router::Entry, components : Components) : JSON::Any
      doc = entry.doc
      public = @public.includes?("#{entry.method} #{entry.pattern}")
      op = {} of String => JSON::Any
      op["tags"] = j([tag(entry)])
      op["summary"] = j(doc.summary || "")
      op["description"] = j(description(entry, public))
      op["operationId"] = j(operation_id(entry))
      op["x-required-role"] = j(public ? "none" : entry.role.wire)
      parameters = parameters(entry, doc)
      op["parameters"] = j(parameters) unless parameters.empty?
      doc.body.try do |body|
        op["requestBody"] = j({required: true, content: {"application/json" => {schema: body.build(components)}}})
      end
      op["responses"] = j(responses(entry, components, public))
      op["security"] = j(public ? [] of String : security(entry))
      JSON::Any.new(op)
    end

    private def description(entry : Router::Entry, public : Bool) : String
      access = public ? "Public: no credentials needed." : "Needs the #{entry.role.wire} role#{entry.role.viewer? ? " or higher (any signed-in caller)" : " or higher"}."
      [entry.doc.description, access].compact.join("\n\n")
    end

    private def parameters(entry : Router::Entry, doc : Doc) : Array(JSON::Any)
      list = [] of JSON::Any
      Document.parameters(entry.pattern).each do |name|
        list << j({name: name, in: "path", required: true, description: "The #{name} in the path (URL-encoded).", schema: {type: "string"}})
      end
      doc.query.try &.each do |name, about|
        list << j({name: name, in: "query", required: false, description: about, schema: {type: INTEGER_QUERY.includes?(name) ? "integer" : "string"}})
      end
      list
    end

    private def responses(entry : Router::Entry, components : Components, public : Bool) : Hash(String, JSON::Any)
      doc = entry.doc
      status = doc.status || 200
      list = {} of String => JSON::Any
      success = {description: status == 204 ? "Done; nothing to return." : "Success."}
      list[status.to_s] = if (schema = doc.returns) && status != 204
                            j(success.merge({content: {"application/json" => {schema: schema.build(components)}}}))
                          else
                            j(success)
                          end
      codes = [] of Int32
      codes << 401 unless public
      codes << 403 unless public && entry.method == "GET"
      codes << 404 unless Document.parameters(entry.pattern).empty?
      codes << 422 if doc.body || doc.query
      codes.concat(doc.errors)
      codes << 503
      codes.uniq.sort.each do |code|
        known = ERRORS[code]? || raise ArgumentError.new("#{entry.method} #{entry.pattern}: no error response for #{code}")
        list[code.to_s] = j({"$ref": "#/components/responses/#{known[0]}"})
      end
      list
    end

    private def security(entry : Router::Entry) : Array(Hash(String, Array(String)))
      cookie = {"sessionCookie" => [] of String}
      cookie["csrfHeader"] = [] of String unless Handler::SAFE.includes?(entry.method)
      [{"bearerAuth" => [] of String}, cookie]
    end

    private def error_responses : Hash(String, JSON::Any)
      ERRORS.values.to_h do |(name, about)|
        {name, j({description: about, content: {"application/json" => {schema: {"$ref": "#/components/schemas/ErrorEnvelope"}}}})}
      end
    end

    private def error_schema(components : Components) : Nil
      components.named("ErrorEnvelope", j({
        type: "object", required: ["error"], additionalProperties: false,
        properties: {error: {
          type: "object", required: ["code", "message", "details", "request_id"],
          properties: {
            code:       {type: "string", description: "Stable and machine-readable: unauthenticated, forbidden, forbidden_role, csrf, not_found, method_not_allowed, conflict, payload_too_large, invalid_request, rate_limited, unavailable, internal_error."},
            message:    {type: "string"},
            details:    {description: "Extra detail, or null."},
            request_id: {type: "string", description: "Also in the X-Request-Id response header; quote it when asking about a failure."},
          },
        }},
      }))
    end

    private def security_schemes
      {
        bearerAuth:    {type: "http", scheme: "bearer", description: "An API token: a token an admin created (jq_...), or one from JOOBQUI_API_TOKENS."},
        sessionCookie: {type: "apiKey", in: "cookie", name: COOKIE, description: "The console's signed-in session. Calls that change state also need the csrfHeader."},
        csrfHeader:    {type: "apiKey", in: "header", name: Handler::CSRF_HEADER, description: "Send #{Handler::CSRF_HEADER}: #{Handler::CSRF_VALUE} on every state-changing call made with the session cookie. Not needed with a bearer token."},
      }
    end

    private def j(value) : JSON::Any
      JSON.parse(value.to_json)
    end
  end
end
