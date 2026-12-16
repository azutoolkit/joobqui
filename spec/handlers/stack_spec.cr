require "../../src/joobqui"
require "../api/support"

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

# Answers every request with 402 and never calls the next handler: a `before_console` handler that refuses everything.
private class StackSpecRefuser
  include HTTP::Handler

  def call(context : HTTP::Server::Context) : Nil
    context.response.status_code = 402
    context.response.print(%({"error":{"code":"refused"}}))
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

    it "sit right after the security headers, before the `before_console` handler and the console" do
      with_probes = JoobQUI.handler_stack(JoobQUI.api_server, before_console: StackSpecBeforeConsole.new, probes: probes)

      names(with_probes)[0..4].should eq(%w[Rescuer Logger SecurityHeaders Probes StackSpecBeforeConsole])
      names(JoobQUI.handler_stack(JoobQUI.api_server, probes: probes)).should eq(%w[Rescuer Logger SecurityHeaders Probes StaticUi SessionManager Authentication Handler Handler JoobQGuard JoobQHealth])
    end

    it "answer 200 for /healthz and /readyz when the handler after them refuses everything, with no cookie or token" do
      gated = JoobQUI.handler_stack(JoobQUI.api_server, before_console: StackSpecRefuser.new, probes: probes)

      ["/healthz", "/readyz"].each do |path|
        reached = false
        context = through_stack(gated, path) { |_| reached = true }

        reached.should be_false
        context.response.status_code.should eq(200)
        context.response.headers["Location"]?.should be_nil
      end

      queues = through_stack(gated, "/api/v1/queues") { |_| }
      queues.response.status_code.should eq(402)
    end

    it "are not in the stack unless given" do
      gated = JoobQUI.handler_stack(JoobQUI.api_server, before_console: StackSpecRefuser.new)

      through_stack(gated, "/healthz") { |_| }.response.status_code.should eq(402)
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
