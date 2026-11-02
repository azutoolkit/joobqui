require "http"
require "json"
require "uri"

module JoobQUI::Api
  # A JSON boolean; any other type is a 422 naming the field (`false` is accepted).
  def self.bool_value(value : JSON::Any, name : String) : Bool
    raw = value.raw
    raw.is_a?(Bool) ? raw : raise Invalid.new("#{name} must be true or false")
  end

  MAX_BODY_BYTES = 262_144
  MAX_PAGE       =     200

  # What an action returns: a status and (optionally) a JSON body.
  struct Response
    getter status : Int32
    getter body : String?
    getter content_type : String
    getter headers : Hash(String, String)

    # True when an Azu endpoint already wrote the answer on the context (`Api::Endpoint.serve`): nothing is left to write.
    getter? written : Bool

    def initialize(@status : Int32, @body : String? = nil, @content_type : String = "application/json",
                   @headers : Hash(String, String) = {} of String => String, @written : Bool = false)
    end

    # `status` is the one the endpoint wrote, for a caller that inspects the action's return value (the handler reads the context).
    def self.written(status : Int32 = 0) : Response
      new(status, written: true)
    end

    # A body the browser saves as `filename` instead of showing.
    def self.download(body : String, content_type : String, filename : String, headers : Hash(String, String) = {} of String => String) : Response
      new(200, body, content_type, headers.merge({"Content-Disposition" => %(attachment; filename="#{filename}"), "X-Content-Type-Options" => "nosniff"}))
    end

    def self.ok(data) : Response
      new(200, data.to_json)
    end

    def self.created(data) : Response
      new(201, data.to_json)
    end

    def self.no_content : Response
      new(204)
    end

    def write_to(context : HTTP::Server::Context) : Nil
      return if written?

      context.response.status_code = status
      headers.each { |name, value| context.response.headers[name] = value }
      body.try do |text|
        context.response.content_type = content_type
        context.response.print(text)
      end
    end
  end

  # One incoming call: path parameters (already decoded), query string and JSON body.
  class Request
    getter context : HTTP::Server::Context
    getter params : Hash(String, String)
    property! principal : Principal
    # What the audit log should say about this request, when more than `METHOD /path` is known; see `audit`.
    getter note : AuditNote?

    @body : JSON::Any?

    def initialize(@context : HTTP::Server::Context, @params : Hash(String, String))
    end

    # Writes the intent row of a `critical` audit note before the action runs; set by the handler.
    property intent : (AuditNote -> Nil)?

    # Names what this request does for the audit log (`actor` and `role` are for a caller that is no principal yet,
    # such as someone signing in). Say it early: a request that then fails is recorded too. Give a target, never a secret.
    # A `critical` action first writes an intent row, and is refused with 503 if that cannot be written.
    def audit(action : String, target : String = "", detail : String? = nil, actor : String? = nil, role : Role? = nil, critical : Bool = false) : AuditNote
      note = AuditNote.new(action, target, detail, actor, role)
      @note = note
      intent.try(&.call(note)) if critical
      note
    end

    def query : URI::Params
      context.request.query_params
    end

    # The header a trusted reverse proxy sets to the caller's address (`JOOBQUI_CLIENT_IP_HEADER`, e.g. `Fly-Client-IP`).
    # Leave it unset unless every request comes through such a proxy, or a client could name itself.
    class_property client_ip_header : String? = ENV["JOOBQUI_CLIENT_IP_HEADER"]?.try(&.strip.presence)

    # Who is calling, for rate limiting. Behind a reverse proxy the socket's peer is the proxy, so the proxy's header
    # (`client_ip_header`) says who it really is.
    # Only an address is taken from the header, so a caller that reaches the app without the proxy cannot fill the
    # throttle with arbitrary keys; anything else falls back to the socket's peer.
    def client : String
      forwarded = Request.client_ip_header.try { |name| context.request.headers[name]?.try(&.split(',').first.strip.presence) }
      forwarded = nil unless forwarded && ip_address?(forwarded)
      forwarded || context.request.remote_address.try(&.as?(Socket::IPAddress)).try(&.address) || "unknown"
    end

    private def ip_address?(value : String) : Bool
      Socket::IPAddress.new(value, 0)
      true
    rescue Socket::Error
      false
    end

    # A positive integer query parameter, clamped to `1..max`.
    def int(name : String, default : Int32, max : Int32 = MAX_PAGE) : Int32
      raw = query[name]?
      return default unless raw && !raw.empty?

      value = raw.to_i? || raise Invalid.new("#{name} must be a number")
      value.clamp(1, max)
    end

    def text(name : String) : String?
      query[name]?.try { |v| v.empty? ? nil : v }
    end

    # The JSON object in the body; an empty body is an empty object.
    def object : Hash(String, JSON::Any)
      parsed = body
      return {} of String => JSON::Any if parsed.raw.nil?

      parsed.as_h? || raise Invalid.new("Request body must be a JSON object")
    end

    # A boolean field: nil when absent or null, true or false otherwise. Anything that is not a boolean is a 422; an explicit
    # `false` is a value, not a missing one.
    def optional_bool(name : String) : Bool?
      value = object[name]?
      return if value.nil? || value.raw.nil?

      Api.bool_value(value, name)
    end

    def string(name : String) : String
      object[name]?.try(&.as_s?).presence || raise Invalid.new("#{name} is required")
    end

    def optional_string(name : String) : String?
      object[name]?.try(&.as_s?).presence
    end

    private def body : JSON::Any
      @body ||= parse_body
    end

    private def parse_body : JSON::Any
      io = context.request.body
      return JSON::Any.new(nil) unless io

      text = String.build { |s| IO.copy(IO::Sized.new(io, MAX_BODY_BYTES + 1), s) }
      raise PayloadTooLarge.new(MAX_BODY_BYTES) if text.bytesize > MAX_BODY_BYTES

      text.blank? ? JSON::Any.new(nil) : JSON.parse(text)
    rescue JSON::ParseException
      raise Invalid.new("Request body is not valid JSON")
    end
  end
end
