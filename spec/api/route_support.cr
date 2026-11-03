require "./support"

module JoobQUI::Api
  # Spec-only response value for closure routes registered on `ApiSpec::SpecRouter`.
  struct Response
    getter status : Int32
    getter body : String?
    getter content_type : String
    getter headers : Hash(String, String)
    getter? written : Bool

    def initialize(@status : Int32, @body : String? = nil, @content_type : String = "application/json",
                   @headers : Hash(String, String) = {} of String => String, @written : Bool = false)
    end

    def self.written(status : Int32 = 0) : Response
      new(status, written: true)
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
end

# What the specs need to know about the API's routes now that Azu's router holds them.
module ApiSpec
  alias Action = JoobQUI::Api::Request -> JoobQUI::Api::Response

  # A route as the specs list it: `GET /queues/:name/jobs`, below the `/api/v1` prefix, with the role it needs.
  record Entry, method : String, pattern : String, role : String, summary : String?

  # Every route of the API's Azu router that a client can call (not the HEAD that goes with a GET, not the live stream).
  def self.entries(router : Azu::Router) : Array(Entry)
    prefix = JoobQUI::Api::Handler::PREFIX
    methods = {Azu::Method::Get, Azu::Method::Post, Azu::Method::Put, Azu::Method::Delete}
    router.route_table.compact_map do |route|
      next unless methods.includes?(route.method) && route.pattern.starts_with?("#{prefix}/")

      pattern = route.pattern[prefix.size..]
      next if pattern == "/stream"

      role = route.requires.try(&.role) || (route.method.get? ? "viewer" : "operator")
      Entry.new(route.method.to_s.upcase, pattern, role, route.summary)
    end
  end

  # A route that runs a closure, for the specs of the handler itself.
  class ClosureTarget
    include Azu::Routable

    getter action : Action

    def initialize(@action : Action)
    end

    def call(context : HTTP::Server::Context)
      request = JoobQUI::Api::Calls.open(context)
      @action.call(request).write_to(context)
    end
  end

  # A private Azu router for the API (what `Api::Server` builds) for specs that register a few routes of their own, or that
  # fetch the action of a route of a resource to call it directly.
  class SpecRouter
    getter config : Azu::Configuration
    getter app : Azu::App
    getter azu : Azu::Router

    def initialize
      @config = JoobQUI::Api::AzuAuth.configure(Azu::Configuration.new)
      @azu = @config.router
      @azu.head_wrapping = false
      @app = Azu::App.new(@config)
    end

    {% for verb in %w[get post put delete] %}
      def {{ verb.id }}(path : String, role : JoobQUI::Api::Role? = nil, summary : String? = nil, &action : Action) : Nil
        role ||= {{ verb == "get" }} ? JoobQUI::Api::Role::Viewer : JoobQUI::Api::Role::Operator
        public = JoobQUI::Api::Handler::PUBLIC.includes?("{{ verb.upcase.id }} #{path}")
        enrolment = JoobQUI::Api::Handler::ENROLMENT.includes?("{{ verb.upcase.id }} #{path}")
        @azu.{{ verb.id }}("#{JoobQUI::Api::Handler::PREFIX}#{path}", ClosureTarget.new(action),
          Azu::RouteOptions.new(public: public, enrolment_exempt: enrolment, role: role.wire, summary: summary))
      end
    {% end %}

    # The API's handler over this router. It is built once: it registers its hooks and the stream route on the router.
    def handler(authenticator : JoobQUI::Api::Authenticator, stream : JoobQUI::Api::Stream::Gate? = nil,
                requests : JoobQUI::Api::Metrics::Requests = JoobQUI::Api::Metrics::Requests.new,
                audit : JoobQUI::Api::AuditLog = JoobQUI::Api::NoAuditLog.new,
                audit_throttle : JoobQUI::Api::AuditThrottle = JoobQUI::Api::OpenAuditThrottle.new) : JoobQUI::Api::Handler
      @handler ||= JoobQUI::Api::Handler.new(@config, @app, authenticator, stream, requests, audit, audit_throttle)
    end

    # The action that serves a call, its path parameters, the role it needs and its pattern.
    def route(method : String, path : String) : {Action, Hash(String, String), JoobQUI::Api::Role, String}
      context = HTTP::Server::Context.new(HTTP::Request.new(method, "#{JoobQUI::Api::Handler::PREFIX}#{path}"), HTTP::Server::Response.new(IO::Memory.new))
      match = @azu.resolve(context) || raise JoobQUI::Api::NotFound.new("No such endpoint: #{method} #{path}")
      route = match.payload
      params = (match.params || {} of String => String).transform_values { |value| URI.decode(value) }
      target = route.endpoint
      action = if target.is_a?(ClosureTarget)
                 target.action
               else
                 ->(req : JoobQUI::Api::Request) do
                   req.context.request.path_params = req.params
                   req.context.joobqui_api_request = req
                   target.call(req.context)
                   JoobQUI::Api::Response.written(req.context.response.status_code)
                 end
               end
      role = route.requires.try(&.role).try { |name| JoobQUI::Api::Role.parse?(name) } || (route.method.get? ? JoobQUI::Api::Role::Viewer : JoobQUI::Api::Role::Operator)
      {action, params, role, route.path.lchop?(JoobQUI::Api::Handler::PREFIX) || route.path}
    end

    def match(method : String, path : String) : {Action, Hash(String, String)}
      action, params, _, _ = route(method, path)
      {action, params}
    end
  end
end
