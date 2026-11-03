require "http/client"
require "http/web_socket"
require "../../services/operations/authly_grant"
require "../../services/control_plane/auth"
require "../../services/control_plane/fleet_reader"

module JoobQUI::ControlPlane
  # Operator-provisioned destinations, never URLs supplied by browser requests.
  # A separate secret binds each service to exactly one organization/environment.
  class OperationsService
    getter organization_id : UUID
    getter environment_id : UUID
    getter origin : String
    getter grants : JoobQUI::Operations::GrantCodec

    def initialize(@organization_id, @environment_id, @origin, secret : String, codec : JoobQUI::Operations::GrantCodec? = nil, @identity : Identity::Runtime? = nil)
      uri = URI.parse(@origin)
      raise ArgumentError.new("Operations service requires an HTTPS origin") unless uri.scheme == "https" && uri.host && uri.user.nil? && uri.password.nil? && {"", "/"}.includes?(uri.path) && uri.query.nil? && uri.fragment.nil?
      @origin = @origin.rstrip('/')
      @grants = codec || JoobQUI::Operations::Grants.new(secret)
    end

    def headers(method : String, target : String, body : String, subject : String, role : String, browser : Bool) : HTTP::Headers
      raise ApiFailure.new(401, "legacy_authentication_retired") if @identity && @grants.is_a?(JoobQUI::Operations::Grants) && !@identity.not_nil!.legacy!
      claims = JoobQUI::Operations::Claims.new(@organization_id, @environment_id, subject, role, browser, method, target, body)
      HTTP::Headers{JoobQUI::Operations::Grants::HEADER => @grants.sign(claims), "X-Requested-With" => "joobqui", "Content-Type" => "application/json"}
    end

    def client : HTTP::Client
      connection = HTTP::Client.new(URI.parse(@origin))
      connection.connect_timeout = 3.seconds
      connection.read_timeout = 30.seconds
      connection.write_timeout = 5.seconds
      connection
    end
  end

  class OperationsServices
    @services = {} of String => OperationsService

    def initialize(path : String? = ENV["JOOBQUI_OPERATIONS_SERVICES_FILE"]?, db : DB::Database? = nil, identity : Identity::Runtime? = nil)
      return unless path
      data = File.read(path)
      raise ArgumentError.new("Operations services file is too large") if data.bytesize > 1_048_576
      entries = JSON.parse(data).as_a
      raise ArgumentError.new("Too many operations services") if entries.size > 256
      entries.each do |entry|
        org, env = UUID.new(entry["organization_id"].as_s), UUID.new(entry["environment_id"].as_s)
        key = "#{org}:#{env}"
        raise ArgumentError.new("Duplicate operations service scope") if @services.has_key?(key)
        protocol = entry["auth_protocol"]?.try(&.as_s?) || "legacy"
        raise ArgumentError.new("Unknown operations authentication protocol") unless %w[legacy authly].includes?(protocol)
        raise ArgumentError.new("All operations services must migrate before retiring legacy auth") if identity.try(&.settings.mode) == "authly" && protocol != "authly"
        codec = protocol == "authly" ? JoobQUI::Operations::AuthlyGrants.new(db.not_nil!, identity.not_nil!.settings, identity) : nil
        secret = codec ? "" : File.read(entry["secret_file"].as_s).strip
        @services[key] = OperationsService.new(org, env, entry["origin"].as_s, secret, codec, identity)
      end
    rescue JSON::ParseException | TypeCastError | KeyError | IO::Error
      raise ArgumentError.new("Invalid operations services file")
    end

    def find(org : UUID, env : UUID) : OperationsService?
      @services["#{org}:#{env}"]?
    end
  end

  class OperationsFleetReader < FleetReader
    def initialize(@services : OperationsServices, @fallback : FleetReader); end

    def sample(environment : T::Environment) : JSON::Any
      service = @services.find(environment.organization_id, environment.id)
      return @fallback.sample(environment) unless service
      client = service.client
      result = client.get("/internal/telemetry", service.headers("GET", "/internal/telemetry", "", "fleet", "viewer", false))
      raise ApiFailure.new(503, "operations_service_unavailable") unless result.status_code == 200 && result.body.bytesize < 8192
      JSON.parse(result.body)
    ensure
      client.try(&.close)
    end
  end

  class OperationsGateway
    include HTTP::Handler
    ROUTE = /\A\/v1\/environments\/([0-9a-fA-F-]{36})\/console(\/.*)\z/
    @slots = ::Channel(Nil).new(32)
    @streams = ::Channel(Nil).new(32)

    def initialize(@services : OperationsServices, @directory : T::Directory, @auth : Authenticator, @audit : T::AuditStore)
      32.times { @slots.send(nil) }
      32.times { @streams.send(nil) }
    end

    def call(context : HTTP::Server::Context) : Nil
      match = ROUTE.match(context.request.path)
      return call_next(context) unless match
      principal = context.joobqui_principal || raise ApiFailure.new(401, "unauthenticated")
      env = UUID.new(match[1])
      raise ApiFailure.new(404, "environment_not_found") unless accessible?(principal, env)
      service = @services.find(principal.organization_id, env) || raise ApiFailure.new(409, "operations_service_not_configured")
      path = match[2]
      raise ApiFailure.new(404, "resource_not_found") unless JoobQUI::Operations.allowed?(context.request.method, path) && path != "/internal/telemetry"
      raise ApiFailure.new(403, "forbidden_role") if !%w[GET HEAD OPTIONS].includes?(context.request.method) && principal.role == T::Role::Viewer
      query = context.request.query_params
      query.delete("organization_id") if query.has_key?("organization_id")
      target = path + (query.empty? ? "" : "?#{query}")
      if path == "/api/v1/stream"
        return stream(context, service, principal, env, target)
      end
      proxy_http(context, service, principal, env, path, target)
    end

    private def proxy_http(context : HTTP::Server::Context, service : OperationsService, principal : Principal, env : UUID, path : String, target : String) : Nil
      with_slot(@slots, "operations_capacity_exhausted") do
        client = nil
        begin
          body = IO::Memory.new
          context.request.body.try { |input| IO.copy(input, body, 1_048_577) }
          raise ApiFailure.new(413, "request_too_large") if body.size > 1_048_576
          actor = principal.kind == "machine" ? "client:#{principal.credential_id}" : "account:#{principal.account_id}"
          mutation = !%w[GET HEAD OPTIONS].includes?(context.request.method)
          @audit.append(principal.organization_id, actor, "operations.#{context.request.method}:#{path}", "pending", env) if mutation
          headers = service.headers(context.request.method, target, body.to_s, actor, principal.role.to_s.downcase, principal.kind == "human" && context.request.headers["Authorization"]?.to_s.empty?)
          headers["Accept"] = context.request.headers["Accept"]? || "application/json"
          client = service.client
          client.exec(context.request.method, target, headers, body.to_s) do |response|
            OperationsGateway.forward_response(response, context.response)
          end
          @audit.append(principal.organization_id, actor, "operations.#{context.request.method}:#{path}", context.response.status_code < 400 ? "success" : "failure", env) if mutation
        rescue ex : ApiFailure
          raise ex
        rescue ex
          STDERR.puts({event: "operations_gateway_failure", type: ex.class.to_s}.to_json)
          raise ApiFailure.new(503, "operations_service_unavailable")
        ensure
          client.try(&.close)
        end
      end
    end

    private def acquire_slot(pool : ::Channel(Nil), error_code : String) : Nil
      select
      when pool.receive
      else
        raise ApiFailure.new(503, error_code)
      end
    end

    private def with_slot(pool : ::Channel(Nil), error_code : String, & : ->) : Nil
      acquire_slot(pool, error_code)
      begin
        yield
      ensure
        pool.send(nil)
      end
    end

    def self.forward_response(response : HTTP::Client::Response, output : HTTP::Server::Response) : Nil
      output.status_code = response.status_code
      %w[Content-Type Content-Disposition Retry-After X-Export-Truncated].each do |name|
        response.headers[name]?.try { |value| output.headers[name] = value }
      end
      output.headers["Cache-Control"] = "no-store"
      # Empty responses (including 204) have no body IO. Stream downloads
      # without collecting them or copying private service cookies/redirects.
      response.body_io?.try { |body| IO.copy(body, output) }
    end

    private def accessible?(principal : Principal, id : UUID) : Bool
      return false if principal.environment_id && principal.environment_id != id
      environment = @directory.find(T::Scope.new(principal.organization_id, id))
      !!(environment && environment.organization_id == principal.organization_id && environment.id == id && environment.status != "disabled")
    end

    private def stream(context, service, principal, env, target) : Nil
      request = context.request
      raise ApiFailure.new(400, "websocket_required") unless request.method == "GET" && request.version == "HTTP/1.1" && request.headers["Upgrade"]?.to_s.downcase == "websocket" && request.headers.includes_word?("Connection", "Upgrade") && request.headers["Sec-WebSocket-Version"]? == "13" && request.headers.has_key?("Sec-WebSocket-Key")
      origin = context.request.headers["Origin"]?.to_s
      host = context.request.headers["Host"]?.to_s
      raise ApiFailure.new(403, "origin_refused") unless {"https://#{host}", "http://#{host}"}.includes?(origin)
      acquire_slot(@streams, "operations_stream_capacity_exhausted")
      released = false
      lock = Mutex.new
      release = -> {
        lock.synchronize do
          unless released
            released = true
            @streams.send(nil)
          end
        end
        nil
      }
      token = context.request.headers["Authorization"]?.try(&.lchop("Bearer ")) || context.request.cookies["joobqui.control_session"]?.try(&.value).to_s
      headers = service.headers("GET", target, "", "account:#{principal.account_id}", principal.role.to_s.downcase, false)
      # The browser never receives the service origin, its secret, or this grant.
      upstream = HTTP::WebSocket.new(URI.parse(service.origin.sub("https://", "wss://") + target), headers: headers)
      HTTP::WebSocketHandler.new do |downstream, _|
        downstream.on_message { |message| upstream.send(message) }
        downstream.on_binary { |message| upstream.send(message) }
        upstream.on_message { |message| downstream.send(message) }
        upstream.on_binary { |message| downstream.send(message) }
        downstream.on_close { release.call; upstream.close rescue nil }
        upstream.on_close { release.call; downstream.close rescue nil }
        spawn do
          loop do
            sleep 5.seconds
            break if downstream.closed? || upstream.closed?
            current = @auth.authenticate(token, principal.organization_id.to_s)
            unless current && !current.mfa_enrolling && current.account_id == principal.account_id && current.role == principal.role && accessible?(current, env)
              downstream.close(HTTP::WebSocket::CloseCode::PolicyViolation)
              upstream.close
              break
            end
          end
        rescue
          downstream.close rescue nil
          upstream.close rescue nil
        end
        spawn do
          upstream.run
        rescue
          downstream.close rescue nil
        ensure
          release.call
        end
      end.call(context)
    rescue ex
      release.try(&.call)
      upstream.try(&.close) rescue nil
      raise ex
    end
  end
end
