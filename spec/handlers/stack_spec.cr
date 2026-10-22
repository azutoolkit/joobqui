require "../../src/joobqui"
require "../api/support"

# The real pipeline, with a last handler that records whether a request got through to the application.
private def through_stack(stack : Array(HTTP::Handler), path : String, cookies : HTTP::Cookies? = nil, &reached : HTTP::Server::Context -> _) : HTTP::Server::Context
  last = ->(context : HTTP::Server::Context) do
    reached.call(context)
    nil
  end
  chain = HTTP::Server.build_middleware(stack, last)
  request = HTTP::Request.new("GET", path)
  cookies.try(&.add_request_headers(request.headers))
  context = HTTP::Server::Context.new(request, HTTP::Server::Response.new(IO::Memory.new))
  chain.call(context)
  context
end

# A browser that signed in: runs a request through the session handler alone, as the sign-in would.
private def signed_in_browser : HTTP::Cookies
  sessions = [JoobQUI::Handlers::SessionManager.new(JoobQUI.session)] of HTTP::Handler
  sign_in = ->(_context : HTTP::Server::Context) do
    JoobQUI.session.current_session.user_id = 7_i64
    nil
  end
  signing_in = HTTP::Server.build_middleware(sessions, sign_in)
  context = HTTP::Server::Context.new(HTTP::Request.new("GET", "/"), HTTP::Server::Response.new(IO::Memory.new))
  signing_in.call(context)
  HTTP::Cookies.new.tap { |jar| context.response.cookies.each { |cookie| jar << HTTP::Cookie.new(cookie.name, cookie.value) } }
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
    context = through_stack(stack.not_nil!, "/dashboard") { |_| reached = true }

    reached.should be_false
    context.response.status_code.should eq(302)
    context.response.headers["Location"].should eq("/sessions/new?redirect_to=/dashboard")
  end

  it "lets a signed-in user through to those pages: the session is loaded before it is checked" do
    reached = false
    context = through_stack(stack.not_nil!, "/dashboard", signed_in_browser) { |_| reached = true }

    reached.should be_true
    context.response.status_code.should_not eq(302)
  end

  it "still lets anyone through to the pages that are public" do
    reached = false
    through_stack(stack.not_nil!, "/sessions/new") { |_| reached = true }

    reached.should be_true
  end
end
