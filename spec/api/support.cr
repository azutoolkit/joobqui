require "spec"
require "azu/testing"
# A throwaway Pro developer licence, installed before any Server/Client is built, so the API specs exercise the
# licensed path (joobq-pro 0.3.0 enforces the licence at every Pro entry point). Idempotent; install runs at require.
require "../support/pro_license"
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

  # Two spec runs on one Redis break each other: one's flush lands in the middle of the other's example. So the flush
  # also takes a lock key for this run, in the same script; a run that finds another's lock stops instead of flushing.
  # The lock is given back when the process exits, and expires on its own if the process is killed.
  RUN_LOCK     = "joobqui:spec:run"
  RUN_LOCK_TTL = 600

  FLUSH_UNDER_LOCK = <<-LUA
    local holder = redis.call('GET', KEYS[1])
    if holder and holder ~= ARGV[1] then return holder end
    redis.call('FLUSHDB')
    redis.call('SET', KEYS[1], ARGV[1], 'EX', ARGV[2])
    return ''
    LUA

  RELEASE_LOCK = "if redis.call('GET', KEYS[1]) == ARGV[1] then return redis.call('DEL', KEYS[1]) end return 0"

  class_getter run_id : String = "#{System.hostname}:#{Process.pid}:#{Random::Secure.hex(6)}"
  @@holding = false

  # Flushes the test Redis and takes the lock, unless another run holds it: then it flushes nothing and names the holder.
  def self.flush_under_lock : String?
    holder = store.redis.eval(FLUSH_UNDER_LOCK, [RUN_LOCK], [run_id, RUN_LOCK_TTL.to_s]).to_s
    return holder unless holder.empty?
    unless @@holding
      @@holding = true
      at_exit { store.redis.eval(RELEASE_LOCK, [RUN_LOCK], [run_id]) rescue nil }
    end
    nil
  end

  def self.flush_test_redis : Nil
    return unless holder = flush_under_lock
    abort "Another spec run (#{holder}) is using Redis #{ENV["REDIS_HOST"]? || "localhost"}:#{ENV["REDIS_PORT"]? || 6379}: " \
          "these specs flush it, so two runs break each other. Wait for it, give this run its own Redis, " \
          "or, if that run is gone, delete the key #{RUN_LOCK} (it expires after #{RUN_LOCK_TTL} s).", 2
  end

  def self.reset : Nil
    flush_test_redis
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
