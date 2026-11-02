require "./support"

describe JoobQUI::Api::Handler do
  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    ApiSpec.reset
  end

  describe "authentication" do
    it "answers 401 in the JSON envelope (never a redirect) without credentials" do
      reply = ApiSpec.get("/api/v1/queues", headers: {} of String => String)

      reply.status.should eq(401)
      reply.headers["Content-Type"].should eq("application/json")
      reply["error"]["code"].as_s.should eq("unauthenticated")
      reply["error"]["request_id"].as_s.should_not be_empty
      reply.headers["X-Request-Id"].should eq(reply["error"]["request_id"].as_s)
    end

    it "tells a stranger nothing about which routes exist: 401 before 404 or 405" do
      ["/api/v1/nothing-here", "/api/v1/queues/default/pause", "/api/v1/workflows/x/steps"].each do |path|
        ApiSpec.get(path, headers: {} of String => String).status.should eq(401)
      end
      ApiSpec.call("DELETE", "/api/v1/queues", headers: {} of String => String).status.should eq(401)

      ApiSpec.get("/api/v1/nothing-here").status.should eq(404) # signed in, it is a 404 and a 405
      ApiSpec.call("DELETE", "/api/v1/queues").status.should eq(405)
    end

    it "rejects a wrong token and accepts the right one" do
      ApiSpec.get("/api/v1/queues", headers: {"Authorization" => "Bearer nope"}).status.should eq(401)
      ApiSpec.get("/api/v1/queues").status.should eq(200)
    end

    describe "the live stream's origin check" do
      it "refuses a browser session coming from another origin, and lets the console's own through" do
        ApiSpec.browser.user = "ada@example.com"
        console = {"Host" => "console.example", "Origin" => "https://console.example"}

        elsewhere = ApiSpec.get("/api/v1/stream", headers: console.merge({"Origin" => "https://evil.example"}), csrf: false)
        elsewhere.status.should eq(403)
        elsewhere["error"]["code"].as_s.should eq("origin")

        ApiSpec.get("/api/v1/stream", headers: console.merge({"Origin" => "https://console.example:8443"}), csrf: false).status.should eq(403) # another port is another origin
        ApiSpec.get("/api/v1/stream", headers: console, csrf: false).status.should_not eq(403)
        ApiSpec.get("/api/v1/stream", headers: {"Host" => "console.example"}, csrf: false).status.should_not eq(403) # scripts send no Origin
      end

      it "does not apply to bearer tokens" do
        headers = ApiSpec::HEADER.merge({"Host" => "console.example", "Origin" => "https://evil.example"})

        ApiSpec.get("/api/v1/stream", headers: headers, csrf: false).status.should_not eq(403)
      end
    end

    it "keeps /capabilities public so the sign-in page can adapt" do
      reply = ApiSpec.get("/api/v1/capabilities", headers: {} of String => String)

      reply.status.should eq(200)
      reply["api_version"].as_i.should eq(1)
      reply["features"]["workflows"].as_bool.should be_true
      reply["features"]["latency_percentiles"].as_bool.should be_true
      reply["features"]["latency_by_queue"].as_bool.should be_true
      reply["versions"]["joobqui"].as_s.should eq("spec")
    end

    it "does not need the CSRF header for bearer tokens" do
      ApiSpec.post("/api/v1/queues/default/pause", csrf: false).status.should eq(204)
    end

    it "slows password guessing: five failures lock that user out of this client for a while" do
      guess = ->(password : String) { ApiSpec.post("/api/v1/session", {user: "mallory", password: password}, headers: {} of String => String) }

      5.times { guess.call("wrong").status.should eq(401) }

      locked = guess.call("wrong")
      locked.status.should eq(429)
      locked["error"]["code"].as_s.should eq("rate_limited")
      locked.headers["Retry-After"].to_i.should be > 0
      ApiSpec.post("/api/v1/session", {user: "ada", password: "lovelace"}, headers: {} of String => String).status.should eq(200) # others are unaffected
    end

    it "requires the CSRF header for state changes made with a browser session" do
      ApiSpec.browser.user = "ada@example.com"
      cookie = {} of String => String

      denied = ApiSpec.post("/api/v1/queues/default/pause", headers: cookie, csrf: false)
      denied.status.should eq(403)
      denied["error"]["code"].as_s.should eq("csrf")
      ApiSpec.store.paused?("default").should be_false

      ApiSpec.post("/api/v1/queues/default/pause", headers: cookie).status.should eq(204)
      ApiSpec.get("/api/v1/session", headers: cookie, csrf: false)["user"].as_s.should eq("ada@example.com")
    end

    it "signs in with a name and password (CSRF header required), and signs out" do
      no_header = ApiSpec.post("/api/v1/session", {user: "ada", password: "lovelace"}, headers: {} of String => String, csrf: false)
      no_header.status.should eq(403)

      bad = ApiSpec.post("/api/v1/session", {user: "ada", password: "wrong"}, headers: {} of String => String)
      bad.status.should eq(401)

      ok = ApiSpec.post("/api/v1/session", {user: "ada", password: "lovelace"}, headers: {} of String => String)
      ok.status.should eq(200)
      ok["user"].as_s.should eq("ada@example.com") # who the account is, as GET /session reports it

      ApiSpec.call("DELETE", "/api/v1/session").status.should eq(204)
      ApiSpec.credentials.signed_out.should be_true
    end
  end

  describe "routing and input" do
    it "answers 404 for unknown endpoints and 405 (with Allow) for the wrong method" do
      ApiSpec.get("/api/v1/nope").status.should eq(404)

      wrong = ApiSpec.call("DELETE", "/api/v1/queues")
      wrong.status.should eq(405)
      wrong.headers["Allow"].should eq("GET")
    end

    it "does not touch requests outside /api/v1" do
      called = false
      handler = ApiSpec::SpecRouter.new.handler(JoobQUI::Api::Authenticators.new([] of JoobQUI::Api::Authenticator))
      handler.next = ->(_c : HTTP::Server::Context) { called = true; nil }
      request = HTTP::Request.new("GET", "/dashboard")
      handler.call(HTTP::Server::Context.new(request, HTTP::Server::Response.new(IO::Memory.new)))
      called.should be_true
    end

    it "answers 422 for a body that is not JSON, and 413 for one that is too large" do
      ApiSpec.call("POST", "/api/v1/queues/default/clear", "{oops").status.should eq(204) # no body needed: ignored
      bad = ApiSpec.call("PUT", "/api/v1/queues/default/concurrency", "{oops")
      bad.status.should eq(422)
      bad["error"]["code"].as_s.should eq("invalid_request")

      big = ApiSpec.call("PUT", "/api/v1/queues/default/concurrency", %({"concurrency":1,"pad":"#{"x" * 300_000}"}))
      big.status.should eq(413)
    end

    it "answers 415 for a body that is not declared as JSON, and still takes a call without a body" do
      request = HTTP::Request.new("PUT", "/api/v1/queues/default/concurrency", HTTP::Headers{"Content-Type" => "text/plain"}, %({"concurrency":2}))
      ApiSpec::HEADER.each { |k, v| request.headers[k] = v }
      request.headers["X-Requested-With"] = "joobqui"
      io = IO::Memory.new
      response = HTTP::Server::Response.new(io)
      ApiSpec.server.handler.call(HTTP::Server::Context.new(request, response))
      response.close
      reply = HTTP::Client::Response.from_io(IO::Memory.new(io.to_s))
      reply.status_code.should eq(415)
      JSON.parse(reply.body)["error"]["code"].as_s.should eq("unsupported_media_type")

      ApiSpec.post("/api/v1/queues/default/pause").status.should eq(204)
    end

    it "answers 503, not 500, when Redis does not answer" do
      router = ApiSpec::SpecRouter.new
      router.get("/down") { |_| raise ::Redis::ConnectionError.new("connection refused to redis://secret-host:6379") }
      handler = router.handler(JoobQUI::Api::BearerTokens.new([JoobQUI::Api::BearerTokens.hash("t")]))
      request = HTTP::Request.new("GET", "/api/v1/down", HTTP::Headers{"Authorization" => "Bearer t"})
      io = IO::Memory.new
      response = HTTP::Server::Response.new(io)
      handler.call(HTTP::Server::Context.new(request, response))
      response.close

      io.to_s.should contain("503")
      io.to_s.should contain("unavailable")
      io.to_s.should_not contain("secret-host")
    end

    it "treats /capabilities/ like /capabilities: public, and does not serve a doubled slash" do
      ApiSpec.get("/api/v1/capabilities/", headers: {} of String => String).status.should eq(200)
      ApiSpec.get("/api/v1//capabilities", headers: {} of String => String).status.should eq(401) # not a route: a stranger is asked to sign in
    end

    it "never leaks internals on an unexpected error" do
      router = ApiSpec::SpecRouter.new
      router.get("/boom") { |_| raise "database password is hunter2" }
      handler = router.handler(JoobQUI::Api::BearerTokens.new([JoobQUI::Api::BearerTokens.hash("t")]))
      request = HTTP::Request.new("GET", "/api/v1/boom", HTTP::Headers{"Authorization" => "Bearer t"})
      io = IO::Memory.new
      response = HTTP::Server::Response.new(io)
      handler.call(HTTP::Server::Context.new(request, response))
      response.close

      io.to_s.should contain("500")
      io.to_s.should contain("internal_server_error")
      io.to_s.should_not contain("hunter2")
    end
  end
end
