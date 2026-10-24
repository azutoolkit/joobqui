require "spec"
require "../../src/api"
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

  # Runs one request through the handler without a socket.
  def self.call(method : String, path : String, body : String? = nil, headers : Hash(String, String) = HEADER,
                csrf : Bool = true, on : JoobQUI::Api::Server = server) : Reply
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

  def self.get(path : String, **opts) : Reply
    call("GET", path, **opts)
  end

  def self.post(path : String, body = nil, **opts) : Reply
    call("POST", path, body.try(&.to_json), **opts)
  end
end
