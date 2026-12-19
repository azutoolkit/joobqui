require "log/spec"
require "../../src/joobqui"
require "../api/support"
require "../api/route_support"

# The real pipeline, with a last handler that records whether a request got through to the application.
private def through_stack(stack : Array(HTTP::Handler), path : String, cookies : HTTP::Cookies? = nil, method : String = "GET", headers : Hash(String, String) = {} of String => String, &reached : HTTP::Server::Context -> _) : HTTP::Server::Context
  last = ->(context : HTTP::Server::Context) do
    reached.call(context)
    nil
  end
  chain = HTTP::Server.build_middleware(stack, last)
  request = HTTP::Request.new(method, path)
  headers.each { |name, value| request.headers[name] = value }
  cookies.try(&.add_request_headers(request.headers))
  context = HTTP::Server::Context.new(request, HTTP::Server::Response.new(IO::Memory.new))
  chain.call(context)
  context
end

# A browser that signed in: runs a request through the session handler alone, as the sign-in would.
private def signed_in_browser(role : String = "operator") : HTTP::Cookies
  sessions = [JoobQUI::Handlers::SessionManager.new(JoobQUI.session)] of HTTP::Handler
  sign_in = ->(_context : HTTP::Server::Context) do
    JoobQUI.session.current_session.user_id = 7_i64
    JoobQUI.session.current_session.role = role
    nil
  end
  signing_in = HTTP::Server.build_middleware(sessions, sign_in)
  context = HTTP::Server::Context.new(HTTP::Request.new("GET", "/"), HTTP::Server::Response.new(IO::Memory.new))
  signing_in.call(context)
  HTTP::Cookies.new.tap { |jar| context.response.cookies.each { |cookie| jar << HTTP::Cookie.new(cookie.name, cookie.value) } }
end

private class StackSpecLog
  include HTTP::Handler

  def call(context : HTTP::Server::Context) : Nil
    call_next(context)
  end
end

private class StackSpecOutermost < StackSpecLog
end

private class StackSpecBeforeConsole < StackSpecLog
end

# Answers every request with 503 and never calls the next handler: a gate before the console that lets nothing through.
private class StackSpecClosedGate
  include HTTP::Handler

  def call(context : HTTP::Server::Context) : Nil
    context.response.status_code = 503
    context.response.print(%({"error":{"code":"closed"}}))
  end
end

private def names(stack : Array(HTTP::Handler)) : Array(String)
  stack.map { |handler| handler.class.name.split("::").last }
end

describe "the request pipeline" do
  stack = nil.as(Array(HTTP::Handler)?)

  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    ApiSpec.reset
    stack ||= JoobQUI.handler_stack(JoobQUI.api_server)
  end

  it "sends a visitor who is not signed in to the sign-in page, for pages that need an account" do
    reached = false
    context = through_stack(stack.not_nil!, "/private") { |_| reached = true }

    reached.should be_false
    context.response.status_code.should eq(302)
    context.response.headers["Location"].should eq("/ui/login?redirect_to=/private")
  end

  it "lets a signed-in user through to those pages: the session is loaded before it is checked" do
    reached = false
    context = through_stack(stack.not_nil!, "/private", signed_in_browser) { |_| reached = true }

    reached.should be_true
    context.response.status_code.should_not eq(302)
  end

  it "still lets anyone through to the pages that are public" do
    reached = false
    through_stack(stack.not_nil!, "/accounts/new") { |_| reached = true }
    reached.should be_true

    doc_reached = false
    through_stack(stack.not_nil!, "/documentation") { |_| doc_reached = true }
    doc_reached.should be_true
  end

  it "serves nothing of JoobQ's own REST API but the health check" do
    ["GET", "POST", "DELETE"].each do |verb|
      reached = false
      context = through_stack(stack.not_nil!, "/joobq/jobs/dead", signed_in_browser("admin"), verb, {"X-Requested-With" => "joobqui"}) { |_| reached = true }

      reached.should be_false
      context.response.status_code.should eq(404)
    end

    # The health check is answered by JoobQ itself (it is public), so it is not a 404 from the guard.
    health = through_stack(stack.not_nil!, "/joobq/health/check") { |_| }
    health.response.status_code.should_not eq(404)
  end

  it "has this order by default" do
    names(stack.not_nil!).should eq(%w[Rescuer Logger SecurityHeaders StaticUi SessionManager Authentication Handler Handler JoobQGuard JoobQHealth])
  end

  it "puts the named slots in place: a replaced log, a gate before the console, a gate before everything" do
    api = JoobQUI.api_server
    full = JoobQUI.handler_stack(api, request_log: StackSpecLog.new, outermost: StackSpecOutermost.new, before_console: StackSpecBeforeConsole.new)

    names(full).should eq(%w[StackSpecOutermost Rescuer StackSpecLog SecurityHeaders StackSpecBeforeConsole StaticUi SessionManager Authentication Handler Handler JoobQGuard JoobQHealth])
    names(JoobQUI.handler_stack(api, before_console: StackSpecBeforeConsole.new))[0..4].should eq(%w[Rescuer Logger SecurityHeaders StackSpecBeforeConsole StaticUi])
    names(JoobQUI.handler_stack(api, outermost: StackSpecOutermost.new))[0..1].should eq(%w[StackSpecOutermost Rescuer])
  end

  describe "the probes" do
    probes = JoobQUI::Handlers::Probes.new({"redis" => -> { true }, "database" => -> { true }})

    it "sit right after the security headers, before the gate in front of the console and the console" do
      with_probes = JoobQUI.handler_stack(JoobQUI.api_server, before_console: StackSpecBeforeConsole.new, probes: probes)

      names(with_probes)[0..4].should eq(%w[Rescuer Logger SecurityHeaders Probes StackSpecBeforeConsole])
      names(JoobQUI.handler_stack(JoobQUI.api_server, probes: probes)).should eq(%w[Rescuer Logger SecurityHeaders Probes StaticUi SessionManager Authentication Handler Handler JoobQGuard JoobQHealth])
    end

    it "answer 200 for /healthz and /readyz when the gate before the console refuses everything, with no cookie or token" do
      gated = JoobQUI.handler_stack(JoobQUI.api_server, before_console: StackSpecClosedGate.new, probes: probes)

      ["/healthz", "/readyz"].each do |path|
        reached = false
        context = through_stack(gated, path) { |_| reached = true }

        reached.should be_false
        context.response.status_code.should eq(200)
        context.response.headers["Location"]?.should be_nil
      end

      queues = through_stack(gated, "/api/v1/queues") { |_| }
      queues.response.status_code.should eq(503)
    end

    it "are not in the stack unless given" do
      gated = JoobQUI.handler_stack(JoobQUI.api_server, before_console: StackSpecClosedGate.new)

      through_stack(gated, "/healthz") { |_| }.response.status_code.should eq(503)
    end
  end

  # What `src/app.cr` builds: the access log without query strings, the probes, and the SDK gateway's token check
  # before the console and the API.
  describe "as the server runs it" do
    probes = JoobQUI::Handlers::Probes.new({"redis" => -> { true }, "database" => -> { true }})
    served = nil.as(Array(HTTP::Handler)?)

    before_each do
      served ||= JoobQUI.handler_stack(JoobQUI.api_server, request_log: JoobQUI::Handlers::SafeRequestLog.new,
        before_console: JoobQUI::Handlers::SdkGate.new, probes: probes)
    end

    after_each { JoobQUI::Settings::Live.reset }

    it "has this order, with no licence gate anywhere in it" do
      names(served.not_nil!).should eq(%w[Rescuer SafeRequestLog SecurityHeaders Probes SdkGate StaticUi SessionManager Authentication Handler Handler JoobQGuard JoobQHealth])
    end

    it "builds the same stack in src/app.cr" do
      source = File.read(File.join(__DIR__, "../../src/app.cr"))
      source.should contain("request_log: JoobQUI::Handlers::SafeRequestLog.new")
      source.should contain("before_console: JoobQUI::Handlers::SdkGate.new")
      source.should contain("probes: JoobQUI::Handlers::Probes.default")
    end

    it "sends no referrer and the console's policy on every answer: a page, an API error, a probe, a refused SDK call" do
      JoobQUI::Settings::Live.replace({"JOOBQUI_SDK_TOKEN" => nil.as(String?)})
      {"/private" => 302, "/api/v1/queues" => 401, "/healthz" => 200, "/api/v1/sdk/tasks" => 503}.each do |path, status|
        context = through_stack(served.not_nil!, path) { |_| }
        {path, context.response.status_code}.should eq({path, status})
        context.response.headers["Referrer-Policy"].should eq("no-referrer")
        context.response.headers["X-Content-Type-Options"].should eq("nosniff")
        context.response.headers["Content-Security-Policy"].should contain("default-src 'self'")
      end
    end

    it "asks only the SDK gateway for the SDK token, and answers nothing with 402" do
      JoobQUI::Settings::Live.replace({"JOOBQUI_SDK_TOKEN" => "t" * 40} of String => String?)
      running = served.not_nil!
      through_stack(running, "/api/v1/sdk/tasks") { |_| }.response.status_code.should eq(401)
      through_stack(running, "/api/v1/sdk/tasks", headers: {"Authorization" => "Bearer wrong"}) { |_| }.response.status_code.should eq(401)
      # The gateway's public description needs no token.
      through_stack(running, "/api/v1/sdk/openapi.json") { |_| }.response.status_code.should eq(200)
      # The console and its API are the session's and the API's to guard, as without the gate.
      through_stack(running, "/api/v1/capabilities") { |_| }.response.status_code.should eq(200)
      through_stack(running, "/api/v1/queues") { |_| }.response.status_code.should eq(401)
      through_stack(running, "/api/v1/queues", headers: {"Authorization" => "Bearer #{"t" * 40}"}) { |_| }.response.status_code.should eq(401)
      # The licence and "Sign in with JoobQ" routes are no routes: they are answered as any unknown API path is (401
      # before sign-in), and the API's router has nothing under them.
      unknown = through_stack(running, "/api/v1/no-such-route") { |_| }.response.status_code
      unknown.should eq(401)
      %w[/api/v1/license /api/v1/saas/start /api/v1/saas/callback].each do |path|
        {path, through_stack(running, path) { |_| }.response.status_code}.should eq({path, unknown})
      end
      ApiSpec.entries(JoobQUI.api_server.router).map(&.pattern).select(&.matches?(%r{\A/(license|saas|settings/licence)})).should be_empty
      reached = false
      through_stack(running, "/private", signed_in_browser) { |_| reached = true }
      reached.should be_true
    end

    it "logs each request without its query string" do
      Log.capture do |logs|
        through_stack(served.not_nil!, "/api/v1/sso/callback?code=sso-code-very-secret&state=s") { |_| }
        line = logs.@entries.map(&.message).find!(&.includes?(%("event":"request")))
        JSON.parse(line)["method"].as_s.should eq("GET")
        line.should_not contain("sso-code-very-secret")
      end
    end
  end
end

describe "the consoles' script policy" do
  it "allows no inline script and no eval on the self-hosted console and the setup page" do
    [JoobQUI.content_security_policy("no-such-directory"),
     JoobQUI::ScriptPolicy.apply(JoobQUI::Bootstrap::SetupServer::CONSOLE_POLICY, "no-such-directory")].each do |policy|
      policy.should contain("script-src 'self';")
      policy.split("; ").find!(&.starts_with?("script-src")).should_not contain("unsafe")
    end
    JoobQUI.content_security_policy("no-such-directory").should contain("connect-src 'self' ws: wss:")
  end

  it "adds the hash of each inline script of the build it serves, and of nothing else" do
    directory = File.tempname("console-build")
    Dir.mkdir_p(directory)
    begin
      File.write(File.join(directory, "index.html"),
        %(<script type="importmap">{"imports":{}}</script><script src="/ui/_nuxt/a.js"></script><script>boot()</script><script type="application/json">[1]</script>))
      JoobQUI::ScriptPolicy.reset
      scripts = JoobQUI.content_security_policy(directory).split("; ").find!(&.starts_with?("script-src")).split(" ")
      scripts.count(&.starts_with?("'sha256-")).should eq(2)
      scripts.should contain("'sha256-#{Base64.strict_encode(Digest::SHA256.digest("boot()"))}'")
    ensure
      FileUtils.rm_rf(directory)
      JoobQUI::ScriptPolicy.reset
    end
  end
end
