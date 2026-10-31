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

  it "ends every session of an account when its password changes, and only that account's" do
    sign_in = ->(user : Int64) { jar(serve(jar(serve { })) { |_| JoobQUI.session.current_session.user_id = user }) }
    phone, laptop, other = sign_in.call(7_i64), sign_in.call(7_i64), sign_in.call(8_i64)
    [phone, laptop, other].each { |browser| signed_in?(browser).should be_true }

    JoobQUI::SessionRevocations.revoke_all(7_i64)

    signed_in?(phone).should be_false
    signed_in?(laptop).should be_false
    signed_in?(other).should be_true
  end

  it "lets the account sign in again afterwards, on a browser that had visited before" do
    visited = jar(serve { }) # an anonymous session older than the password change
    sleep 3.milliseconds
    JoobQUI::SessionRevocations.revoke_all(7_i64)
    sleep 3.milliseconds

    again = jar(serve(visited) { |_| JoobQUI.session.current_session.user_id = 7_i64 })

    signed_in?(again).should be_true
  end

  it "forgets the cut-off once no session could be older than it" do
    JoobQUI::SessionRevocations.revoke_all(7_i64)

    ApiSpec.store.redis.ttl("joobqui:sessions-ended:7").should be_close(3660, 5)
  end

  it "gives the holder of a revoked cookie a fresh session instead of the old one" do
    browser = jar(serve { })
    browser = jar(serve(browser) { |_| JoobQUI.session.current_session.user_id = 7_i64 })
    serve(browser) { |_| JoobQUI.session.delete }

    now_signed_in = true
    new_id = ""
    reply = serve(browser) do |_|
      now_signed_in = JoobQUI.session.current_session.authenticated?
      new_id = JoobQUI.session.current_session.session_id
    end

    now_signed_in.should be_false
    reply.response.cookies.size.should eq(2) # the browser is handed a new, signed-out session
    reply.response.cookies[JoobQUI.session.session_key].value.should eq(new_id)
  end

  it "leaves other sessions alone" do
    one = jar(serve { })
    one = jar(serve(one) { |_| JoobQUI.session.current_session.user_id = 7_i64 })
    other = jar(serve { })
    other = jar(serve(other) { |_| JoobQUI.session.current_session.user_id = 8_i64 })

    serve(one) { |_| JoobQUI.session.delete }

    signed_in?(other).should be_true
  end

  it "leaves a signed-in user's cookies alone when it cannot ask whether the session was signed out" do
    browser = jar(serve { })
    browser = jar(serve(browser) { |_| JoobQUI.session.current_session.user_id = 7_i64 })
    real = JoobQUI::SessionRevocations.source
    JoobQUI::SessionRevocations.source = -> : ::Redis::PooledClient { raise ::Redis::ConnectionError.new("down") }

    begin
      reached = false
      outage = serve(browser) { |_| reached = true }

      outage.response.status_code.should eq(503)
      reached.should be_false                   # nothing downstream sees a session it could not vouch for
      outage.response.cookies.size.should eq(0) # and the browser keeps the session it has
    ensure
      JoobQUI::SessionRevocations.source = real
    end

    signed_in?(browser).should be_true # back to normal once Redis answers
  end

  it "does not sign out a socket because Redis blinked" do
    session = JoobQUI.session.create
    session.user_id = 7_i64
    session.email = "ada@example.com"
    principal = JoobQUI.signed_in_principal.not_nil!
    real = JoobQUI::SessionRevocations.source
    JoobQUI::SessionRevocations.source = -> : ::Redis::PooledClient { raise ::Redis::ConnectionError.new("down") }

    begin
      principal.alive?.should be_true
    ensure
      JoobQUI::SessionRevocations.source = real
      JoobQUI.session.release # the spec's fiber is not a request: do not leave its session behind
    end
  end

  it "does not report a sign-out it could not record" do
    browser = jar(serve { })
    browser = jar(serve(browser) { |_| JoobQUI.session.current_session.user_id = 7_i64 })
    real = JoobQUI::SessionRevocations.source

    begin
      expect_raises(::Redis::Error) do
        serve(browser) do |_|
          # Redis fails between the request's own check and the sign-out that has to record itself
          JoobQUI::SessionRevocations.source = -> : ::Redis::PooledClient { raise ::Redis::ConnectionError.new("down") }
          JoobQUI.session.delete
        end
      end
    ensure
      JoobQUI::SessionRevocations.source = real
    end
  end

  it "records nothing when a signed-out visitor signs out" do
    anonymous = jar(serve { })

    serve(anonymous) { |_| JoobQUI.session.delete }

    ApiSpec.store.redis.keys("#{JoobQUI::SessionRevocations::PREFIX}*").should be_empty
  end

  it "tells a long-lived connection that its session ended" do
    session = JoobQUI.session.create
    session.user_id = 7_i64
    session.email = "ada@example.com"
    principal = JoobQUI.signed_in_principal.not_nil!
    principal.alive?.should be_true

    JoobQUI::SessionRevocations.revoke(session.session_id, session.expires_at)

    principal.alive?.should be_false
  ensure
    JoobQUI.session.release
  end
end
