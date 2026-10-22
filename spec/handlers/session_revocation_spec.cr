require "../../src/joobqui"
require "../api/support"

# Runs `body` behind a SessionManager, as the browser would; `cookies` are what it sends back.
private def serve(cookies : HTTP::Cookies? = nil, &body : HTTP::Server::Context -> Nil) : HTTP::Server::Context
  request = HTTP::Request.new("GET", "/")
  cookies.try(&.add_request_headers(request.headers))
  context = HTTP::Server::Context.new(request, HTTP::Server::Response.new(IO::Memory.new))
  handler = JoobQUI::Handlers::SessionManager.new(JoobQUI.session)
  handler.next = ->(c : HTTP::Server::Context) { body.call(c) }
  handler.call(context)
  context
end

private def jar(context : HTTP::Server::Context) : HTTP::Cookies
  HTTP::Cookies.new.tap do |cookies|
    context.response.cookies.each { |cookie| cookies << HTTP::Cookie.new(cookie.name, cookie.value) }
  end
end

private def signed_in?(cookies : HTTP::Cookies) : Bool
  seen = false
  serve(cookies) { |_| seen = JoobQUI.session.current_session.authenticated? }
  seen
end

describe JoobQUI::SessionRevocations do
  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    ApiSpec.reset
  end

  it "remembers a signed-out session until it would have expired anyway" do
    JoobQUI::SessionRevocations.revoked?("abc").should be_false

    JoobQUI::SessionRevocations.revoke("abc", 1.hour.from_now)

    JoobQUI::SessionRevocations.revoked?("abc").should be_true
    ApiSpec.store.redis.ttl("joobqui:revoked:abc").should be_close(3600, 5)
  end

  it "does not bother with a session that has already expired" do
    JoobQUI::SessionRevocations.revoke("old", 1.minute.ago)

    JoobQUI::SessionRevocations.revoked?("old").should be_false
  end

  it "makes a copied cookie useless once its owner signs out" do
    browser = jar(serve { })
    browser = jar(serve(browser) { |_| JoobQUI.session.current_session.user_id = 7_i64 })
    signed_in?(browser).should be_true
    copied = browser

    sign_out = serve(browser) { |_| JoobQUI.session.delete }

    signed_in?(jar(sign_out)).should be_false # the browser, after signing out
    signed_in?(copied).should be_false        # someone who kept the cookie
  end

  it "gives the holder of a revoked cookie a fresh session instead of the old one" do
    browser = jar(serve { })
    browser = jar(serve(browser) { |_| JoobQUI.session.current_session.user_id = 7_i64 })
    serve(browser) { |_| JoobQUI.session.delete }

    reply = serve(browser) { }

    reply.response.cookies.size.should eq(2) # the browser is handed a new, signed-out session
  end

  it "leaves other sessions alone" do
    one = jar(serve { })
    one = jar(serve(one) { |_| JoobQUI.session.current_session.user_id = 7_i64 })
    other = jar(serve { })
    other = jar(serve(other) { |_| JoobQUI.session.current_session.user_id = 8_i64 })

    serve(one) { |_| JoobQUI.session.delete }

    signed_in?(other).should be_true
  end

  it "tells a long-lived connection that its session ended" do
    session = JoobQUI.session.create
    session.user_id = 7_i64
    session.email = "ada@example.com"
    principal = JoobQUI.signed_in_principal.not_nil!
    principal.alive?.should be_true

    JoobQUI::SessionRevocations.revoke(session.session_id, session.expires_at)

    principal.alive?.should be_false
  end
end
