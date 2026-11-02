require "./support"

private alias Api = JoobQUI::Api

# An endpoint with something to show for each case. `hits` is shared by reference: the router's copy of a struct
# endpoint is copied per request, and the spec still has to see whether it ran.
private struct HelloEndpoint
  include Azu::Endpoint(Api::NoInput, Azu::Response::Json(NamedTuple(hello: String)))

  def initialize(@hits : Array(Int32), @fail : Symbol = :none)
  end

  def call : Azu::Response::Json(NamedTuple(hello: String))
    @hits << 1
    case @fail
    when :not_found then raise Api::NotFound.new("No such hello")
    when :redis     then raise ::Redis::ConnectionError.new("connection refused to redis://secret-host:6379")
    end
    Azu::Response::Json.new({hello: "world"})
  end
end

private def call_api(router : ApiSpec::SpecRouter, method : String, path : String, token : String? = "t") : HTTP::Client::Response
  auth = Api::BearerTokens.new([Api::BearerTokens.hash("t")]) # the operator token
  handler = router.handler(auth)
  request = HTTP::Request.new(method, path, HTTP::Headers{"X-Requested-With" => "joobqui"})
  request.headers["Authorization"] = "Bearer #{token}" if token
  io = IO::Memory.new
  response = HTTP::Server::Response.new(io)
  handler.call(HTTP::Server::Context.new(request, response))
  response.close
  HTTP::Client::Response.from_io(IO::Memory.new(io.to_s))
end

private def routed(fail : Symbol = :none, role : Api::Role? = nil) : {ApiSpec::SpecRouter, Array(Int32)}
  hits = [] of Int32
  endpoint = HelloEndpoint.new(hits, fail)
  router = ApiSpec::SpecRouter.new
  options = role ? Azu::RouteOptions.new(role: role.wire, summary: "Says hello") : Azu::RouteOptions.new(summary: "Says hello")
  router.azu.get("#{Api::Handler::PREFIX}/hello", endpoint, options)
  {router, hits}
end

describe "an Azu endpoint served by the API" do
  it "lets an Azu endpoint answer a call to /api/v1: once, as JSON, with the handler's headers" do
    router, hits = routed
    reply = call_api(router, "GET", "/api/v1/hello")

    reply.status_code.should eq(200)
    reply.headers["Content-Type"].should start_with("application/json")
    reply.headers["Cache-Control"].should eq("no-store")
    reply.headers["X-Request-Id"].should_not be_empty
    JSON.parse(reply.body).as_h.should eq({"hello" => "world"}) # one document: nothing written twice
    hits.size.should eq(1)
  end

  it "turns an Api::Error raised inside the endpoint into the error envelope, with the request id" do
    router, _ = routed(:not_found)
    reply = call_api(router, "GET", "/api/v1/hello")

    reply.status_code.should eq(404)
    body = JSON.parse(reply.body)
    body["error"]["code"].as_s.should eq("not_found")
    body["error"]["message"].as_s.should eq("No such hello")
    body["error"]["request_id"].as_s.should eq(reply.headers["X-Request-Id"])
  end

  it "still answers 503 and hides the detail when the endpoint hits a Redis error" do
    router, _ = routed(:redis)
    reply = call_api(router, "GET", "/api/v1/hello")

    reply.status_code.should eq(503)
    JSON.parse(reply.body)["error"]["code"].as_s.should eq("unavailable")
    reply.body.should_not contain("secret-host")
  end

  it "checks authentication and the role before the endpoint runs" do
    router, hits = routed(role: Api::Role::Admin)

    call_api(router, "GET", "/api/v1/hello", token: nil).status_code.should eq(401)
    forbidden = call_api(router, "GET", "/api/v1/hello") # the operator token
    forbidden.status_code.should eq(403)
    JSON.parse(forbidden.body)["error"]["code"].as_s.should eq("forbidden_role")
    hits.should be_empty
  end

  it "writes nothing for a response that is already written" do
    io = IO::Memory.new
    response = HTTP::Server::Response.new(io)
    context = HTTP::Server::Context.new(HTTP::Request.new("GET", "/"), response)
    response.print("already here")

    Api::Response.written.write_to(context)
    response.close
    io.to_s.should contain("already here")
    io.to_s.should contain("200")
    io.to_s.scan("already here").size.should eq(1)
  end
end

describe JoobQUI::Api::Contract do
  it "reads a blank body and a literal null as an empty object, and refuses anything that is not an object" do
    read = ->(body : String?) do
      request = HTTP::Request.new("POST", "/", HTTP::Headers.new, body)
      JoobQUI::Api::Contract.read_body(HTTP::Server::Context.new(request, HTTP::Server::Response.new(IO::Memory.new)))
    end

    read.call(nil).should eq("{}")
    read.call("  ").should eq("{}")
    read.call("null").should eq("{}")
    read.call(%({"a":1})).should eq(%({"a":1}))
    expect_raises(JoobQUI::Api::Invalid, "Request body must be a JSON object") { read.call("[1]") }
    expect_raises(JoobQUI::Api::Invalid, "Request body is not valid JSON") { read.call("{oops") }
  end
end
