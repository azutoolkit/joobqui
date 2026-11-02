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

  alias Action = Request -> Response

  # Maps `METHOD /path/:param` to actions. Segments are matched before decoding,
  # so an id containing an encoded slash (`wf%2F1`) stays one segment.
  class Router
    private record Route, method : String, segments : Array(String), action : Action, role : Role, doc : OpenApi::Doc

    # A route as the API description lists it: the pattern is `/queues/:name/pause`.
    record Entry, method : String, pattern : String, role : Role, doc : OpenApi::Doc

    # What Azu's router holds for a route: the index of the `Route` it stands for, written on the context when the
    # router dispatches to it. The router matches and decodes the parameters; the API's own action runs later.
    private class Marker
      include Azu::Routable

      def initialize(@index : Int32)
      end

      def call(context : HTTP::Server::Context)
        context.joobqui_route_index = @index
      end
    end

    VERBS = {"GET" => Azu::Method::Get, "POST" => Azu::Method::Post, "PUT" => Azu::Method::Put, "DELETE" => Azu::Method::Delete}

    def initialize
      @routes = [] of Route
      @config = AzuAuth.configure(Azu::Configuration.new)
      @azu = @config.router
      @azu.method_override = false
      @azu.method_not_allowed = true
      @azu.head_wrapping = false
    end

    # The API's private Azu configuration: its router (the routes below), the auth rules and the CSRF header guard.
    getter config : Azu::Configuration

    # `role` is the least a caller needs: reading is for viewers, and anything that changes state needs an operator
    # unless the route says otherwise.
    # `summary` (and the rest of `OpenApi::Doc`) is what the API description says about the route; every route needs a summary.
    {% for verb in %w[get post put delete] %}
      def {{ verb.id }}(path : String, role : Role? = nil, summary : String? = nil, tag : String? = nil, description : String? = nil,
                        body : OpenApi::Schema? = nil, returns : OpenApi::Schema? = nil, status : Int32? = nil,
                        query : Hash(String, String)? = nil, errors : Array(Int32) = [] of Int32, &action : Action) : Nil
        doc = OpenApi::Doc.new(summary, tag, description, body, returns, status, query, errors)
        add({{ verb.upcase }}, path, action, role, doc)
      end

      # The same, for a route served by an Azu endpoint: the router keeps the endpoint and runs it through `Endpoint.serve`.
      def {{ verb.id }}(path : String, *, endpoint : Azu::Routable, role : Role? = nil, summary : String? = nil, tag : String? = nil,
                        description : String? = nil, body : OpenApi::Schema? = nil, returns : OpenApi::Schema? = nil, status : Int32? = nil,
                        query : Hash(String, String)? = nil, errors : Array(Int32) = [] of Int32) : Nil
        doc = OpenApi::Doc.new(summary, tag, description, body, returns, status, query, errors)
        add({{ verb.upcase }}, path, ->(req : Request) { Endpoint.serve(endpoint, req) }, role, doc)
      end
    {% end %}

    private def add(verb : String, path : String, action : Action, role : Role?, doc : OpenApi::Doc) : Nil
      segments = path.split('/', remove_empty: true)
      pattern = "/#{segments.join('/')}"
      role ||= verb == "GET" ? Role::Viewer : Role::Operator
      @azu.add(pattern, Marker.new(@routes.size), VERBS[verb], route_options(verb, pattern, role))
      @routes << Route.new(verb, segments, action, role, doc)
    end

    # Registers every route on `config`'s router below `prefix`, each served by a `Pipeline::RouteTarget`, and makes the
    # router answer an unknown path or verb with this router's 404/405 (the API's wording and `Allow` list).
    def install(config : Azu::Configuration, prefix : String, dispatch : Pipeline::Dispatch) : Nil
      azu = config.router
      azu.method_override = false
      azu.head_wrapping = false
      azu.method_not_allowed = true
      @routes.each do |route|
        pattern = "/#{route.segments.join('/')}"
        azu.add("#{prefix}#{pattern}", Pipeline::RouteTarget.new(pattern, route.role, route.action, dispatch), VERBS[route.method],
          route_options(route.method, pattern, route.role))
      end
      azu.not_found = ->(context : HTTP::Server::Context) { refuse(context) }
      azu.method_not_allowed = ->(context : HTTP::Server::Context, _allowed : Array(String)) { refuse(context) }
    end

    private def refuse(context : HTTP::Server::Context) : Nil
      route(context.request.method, context.api_call.path)
      nil
    end

    private def route_options(verb : String, pattern : String, role : Role) : Azu::RouteOptions
      key = "#{verb} #{pattern}"
      Azu::RouteOptions.new(public: Handler::PUBLIC.includes?(key), enrolment_exempt: Handler::ENROLMENT.includes?(key), role: role.wire)
    end

    # Every route in the order it was registered, for the API description.
    def entries : Array(Entry)
      @routes.map { |route| Entry.new(route.method, "/#{route.segments.join('/')}", route.role, route.doc) }
    end

    # The action for a call, its path parameters, the least role that may make it, and the route's pattern
    # (`/queues/:name/pause`), which metrics label by because it does not grow with the ids in the path.
    # Azu's router matches (and decodes the parameters); a path that matches under other verbs is a 405.
    def route(method : String, raw_path : String) : {Action, Hash(String, String), Role, String}
      index, params = dispatch(method, raw_path)
      if index
        route = @routes[index]
        return {route.action, params, route.role, "/#{route.segments.join('/')}"}
      end

      allowed = VERBS.keys.select { |verb| verb != method && dispatch(verb, raw_path)[0] }
      raise MethodNotAllowed.new(allowed, known_pattern(allowed.first?, raw_path)) unless allowed.empty?

      raise NotFound.new("No such endpoint: #{method} #{raw_path}")
    end

    private def dispatch(method : String, raw_path : String) : {Int32?, Hash(String, String)}
      # Empty segments are squeezed out (`//capabilities` is `/capabilities`), as `Handler.public?` does, so a path is
      # as public as the route it reaches.
      path = "/#{raw_path.split('/', remove_empty: true).join('/')}"
      context = HTTP::Server::Context.new(HTTP::Request.new(method, path), HTTP::Server::Response.new(IO::Memory.new))
      return {nil, {} of String => String} unless @azu.resolve(context)

      @azu.process(context)
      {context.joobqui_route_index, context.request.path_params}
    end

    private def known_pattern(verb : String?, raw_path : String) : String?
      return unless verb
      index = dispatch(verb, raw_path)[0] || return
      "/#{@routes[index].segments.join('/')}"
    end

    def match(method : String, raw_path : String) : {Action, Hash(String, String)}
      action, params, _, _ = route(method, raw_path)
      {action, params}
    end
  end
end

class HTTP::Server::Context
  property joobqui_route_index : Int32?
end
