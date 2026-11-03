require "spec"
require "azu/testing"
require "../../src/services/api"
require "../../src/workflows/smoke_test"

# A job that can sit in queues and the dead-letter set.
class ApiSpecJob
  include JoobQ::Job

  def initialize(@queue = "default")
    @retries = 0
    @max_retries = 0
  end

  def perform
  end
end

module ApiSpec
  TOKEN  = "spec-token"
  HEADER = {"Authorization" => "Bearer #{TOKEN}"}
  # What a WebSocket handshake adds: the stream is a WebSocket route, so only these requests reach it.
  UPGRADE = {"Upgrade" => "websocket", "Connection" => "Upgrade", "Sec-WebSocket-Key" => "dGhlIHNhbXBsZSBub25jZQ==", "Sec-WebSocket-Version" => "13"}

  class Fake < JoobQUI::Api::Credentials
    getter signed_out = false
    getter signed_up = [] of String

    def sign_in(user : String, password : String) : JoobQUI::Api::SignedIn?
      JoobQUI::Api::SignedIn.new("ada@example.com", JoobQUI::Api::Role::Operator) if user.downcase.strip == "ada" && password == "lovelace"
    end

    getter signed_up_roles = [] of JoobQUI::Api::Role

    def sign_up(email : String, username : String, password : String, role : JoobQUI::Api::Role = JoobQUI::Api::Role::Viewer) : Nil
      raise JoobQUI::Api::Invalid.new("Email is already registered") if email.downcase.strip == "ada@example.com"

      signed_up << "#{email}|#{username}|#{password}"
      signed_up_roles << role
    end

    def sign_out(context : HTTP::Server::Context) : Nil
      @signed_out = true
    end
  end

  # The signed-in browser, controllable from specs.
  class Browser
    property user : String?
    property role = JoobQUI::Api::Role::Operator
  end

  class_getter browser = Browser.new
  class_getter credentials = Fake.new
  class_getter store : JoobQ::RedisStore { JoobQ::RedisStore.instance }

  # A server whose sign-up policy is the given one (a fresh throttle and invites each time).
  def self.build_server(sign_up : JoobQUI::Api::SignUp) : JoobQUI::Api::Server
    authenticator = JoobQUI::Api::Authenticators.new([
      JoobQUI::Api::BearerTokens.new([JoobQUI::Api::BearerTokens.hash(TOKEN)]),
      JoobQUI::Api::SessionCookie.new(-> { browser.user.try { |name| JoobQUI::Api::Principal.new(name, cookie: true, role: browser.role) } }),
    ] of JoobQUI::Api::Authenticator)
    catalog = JoobQUI::Api::StaticQueues.new({"default" => 4, "mailers" => 2})
    JoobQUI::Api::Server.new(authenticator, {"joobqui" => "spec"}, credentials, catalog, store, sign_up: sign_up)
      .register(JoobQUI::Workflows.smoke_test)
  end

  class_getter server : JoobQUI::Api::Server { build_server(JoobQUI::Api::SignUp::Open) }

  # Specs flush the database, so they only run against a Redis meant for tests (`JOOBQ_ENV=test`).
  def self.redis_up? : Bool
    ENV["JOOBQ_ENV"]? == "test" && store.redis.ping == "PONG"
  rescue
    false
  end

  def self.reset : Nil
    store.redis.flushdb
    server.latency.clear
    browser.user = nil
    browser.role = JoobQUI::Api::Role::Operator
  end

  record Reply, status : Int32, headers : HTTP::Headers, body : String do
    def json : JSON::Any
      JSON.parse(body)
    end

    def [](key : String) : JSON::Any
      json[key]
    end

    def []?(key : String) : JSON::Any?
      json[key]?
    end
  end

  # How a request reaches the handler. By default it is called directly; with API_SPEC_TRANSPORT=azu it goes through
  # `Azu::Testing::Client` (the app's dispatcher, as the refactored endpoints will be reached), so every spec that
  # uses ApiSpec can prove the two give the same answers: `API_SPEC_TRANSPORT=azu crystal spec spec/api`.
  def self.through_azu? : Bool
    ENV["API_SPEC_TRANSPORT"]? == "azu"
  end

  # One client per handler (a handler instance can serve one client only), kept for the life of the process.
  @@clients = {} of UInt64 => Azu::Testing::Client

  private def self.client_for(handler : HTTP::Handler) : Azu::Testing::Client
    @@clients[handler.object_id] ||= Azu::Testing::Client.new(Azu::App.default, [handler] of HTTP::Handler)
  end

  # Runs one request through the handler without a socket.
  def self.call(method : String, path : String, body : String? = nil, headers : Hash(String, String) = HEADER,
                csrf : Bool = true, on : JoobQUI::Api::Server = server) : Reply
    return call_through_azu(method, path, body, headers, csrf, on) if through_azu?

    request = HTTP::Request.new(method, path, HTTP::Headers.new, body)
    headers.each { |k, v| request.headers[k] = v }
    request.headers["X-Requested-With"] = "joobqui" if csrf
    request.headers["Content-Type"] = "application/json" if body
    io = IO::Memory.new
    response = HTTP::Server::Response.new(io)
    context = HTTP::Server::Context.new(request, response)
    on.handler.call(context)
    response.close
    parsed = HTTP::Client::Response.from_io(IO::Memory.new(io.to_s))
    Reply.new(parsed.status_code, parsed.headers, parsed.body)
  end

  private def self.call_through_azu(method : String, path : String, body : String?, headers : Hash(String, String), csrf : Bool, on : JoobQUI::Api::Server) : Reply
    sent = headers.dup
    sent["X-Requested-With"] = "joobqui" if csrf
    sent["Content-Type"] = "application/json" if body
    client = client_for(on.handler)
    client.cookies.clear # the direct transport keeps no cookies between calls; a spec that wants one sends it
    answer = client.request(method, path, headers: sent, body: body)
    Reply.new(answer.status_code, answer.headers, answer.body)
  end

  def self.get(path : String, **opts) : Reply
    call("GET", path, **opts)
  end

  def self.post(path : String, body = nil, **opts) : Reply
    call("POST", path, body.try(&.to_json), **opts)
  end
end
