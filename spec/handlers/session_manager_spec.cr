require "spec"
require "../../src/joobqui"

# Runs `body` behind a SessionManager, as the browser would: `cookies` are what it sends back.
private def serve(cookies : HTTP::Cookies? = nil, &body : HTTP::Server::Context -> Nil) : HTTP::Server::Context
  io = IO::Memory.new
  request = HTTP::Request.new("GET", "/")
  cookies.try(&.add_request_headers(request.headers))
  context = HTTP::Server::Context.new(request, HTTP::Server::Response.new(io))
  handler = JoobQUI::Handlers::SessionManager.new(JoobQUI.session)
  handler.next = ->(c : HTTP::Server::Context) { body.call(c) }
  handler.call(context)
  context
end

# The cookies a browser would hold after `context`'s response.
private def jar(context : HTTP::Server::Context) : HTTP::Cookies
  HTTP::Cookies.new.tap do |cookies|
    context.response.cookies.each { |cookie| cookies << HTTP::Cookie.new(cookie.name, cookie.value) }
  end
end

describe JoobQUI::Handlers::SessionManager do
  it "gives a new visitor a session" do
    serve { }.response.cookies.size.should eq(2)
  end

  it "leaves the cookies alone when a request did not change the session" do
    browser = jar(serve { })

    serve(browser) { }.response.cookies.size.should eq(0)
  end

  it "writes them when the session changed, so a sign-in reaches the browser" do
    browser = jar(serve { })

    signed_in = serve(browser) { |_| JoobQUI.session.current_session.user_id = 7_i64 }

    signed_in.response.cookies.size.should eq(2)
    serve(jar(signed_in)) { |_| JoobQUI.session.current_session.authenticated?.should be_true }
  end

  it "does not undo a sign-in when a slower, older request finishes after it" do
    browser = jar(serve { })
    signed_in = serve(browser) { |_| JoobQUI.session.current_session.user_id = 7_i64 }

    stale = serve(browser) { }
    stale.response.cookies.size.should eq(0) # nothing to overwrite the signed-in cookies with
    serve(jar(signed_in)) { |_| JoobQUI.session.current_session.authenticated?.should be_true }
  end

  it "replaces cookies it cannot read" do
    garbage = HTTP::Cookies.new
    garbage << HTTP::Cookie.new(JoobQUI.session.session_key, "not-a-session")
    garbage << HTTP::Cookie.new(JoobQUI.session.data_key, "garbage")

    serve(garbage) { }.response.cookies.size.should eq(2)
  end
end

describe "the API's session authenticator" do
  it "stops honouring a session once it has expired" do
    authenticator = JoobQUI.api_authenticator
    context = HTTP::Server::Context.new(HTTP::Request.new("GET", "/api/v1/queues"), HTTP::Server::Response.new(IO::Memory.new))
    session = JoobQUI.session.create
    session.user_id = 7_i64
    session.email = "ada@example.com"

    authenticator.authenticate(context).try(&.name).should eq("ada@example.com")

    session.expires_at = 1.minute.ago
    authenticator.authenticate(context).should be_nil
  ensure
    JoobQUI.session.release # the spec's fiber is not a request: do not leave its session behind
  end
end
