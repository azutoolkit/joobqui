require "spec"
require "log/spec"
require "../api/route_support"

# What stands in front of the SDK gateway (`JoobQUI::Handlers::SdkGate`) and the server's access log
# (`JoobQUI::Handlers::SafeRequestLog`), each on its own in front of a route that only counts its calls.
module SdkGateSpec
  TOKEN  = "t" * 40
  BEARER = "Bearer #{TOKEN}"

  class Endpoint
    include Azu::Routable
    getter calls = 0
    getter principals = [] of JoobQUI::Api::Principal?

    def call(context : ::HTTP::Server::Context)
      @calls += 1
      @principals << JoobQUI::Api::Handler.principal(context)
      context.response.content_type = "application/json"
      context.response << "{}"
    end
  end

  # The gate in front of *endpoint*, routed at every path the examples ask for.
  def self.client(endpoint : Endpoint = Endpoint.new) : Azu::Testing::Client
    app = Azu::App.new
    %w[/api/v1/sdk/probe /api/v1/sdk/openapi.json /api/v1/sdk /api/v1/queues /api/v1/sdkother /api/v1/settings /ui/index.html /metrics].each do |path|
      app.router.get(path, endpoint)
    end
    app.router.post("/api/v1/sdk/openapi.json", endpoint)
    app.router.post("/api/v1/sdk/jobs", endpoint)
    Azu::Testing::Client.new(app, [JoobQUI::Handlers::SdkGate.new] of ::HTTP::Handler)
  end

  def self.with_settings(values : Hash(String, String?), &)
    JoobQUI::Settings::Live.replace(values)
    yield
  ensure
    JoobQUI::Settings::Live.reset
  end

  def self.sdk(version : String?, authorization : String = BEARER) : ::HTTP::Headers
    headers = ::HTTP::Headers{"Authorization" => authorization}
    headers["X-JoobQ-SDK"] = version if version
    headers
  end

  # One request through the access log alone, in front of a handler that answers *status*.
  def self.logged(method : String, target : String, status : Int32, raises : Bool = false) : String
    last = ->(context : ::HTTP::Server::Context) do
      context.response.status_code = status
      raise "the application failed on #{context.request.resource}" if raises
      nil
    end
    chain = ::HTTP::Server.build_middleware([JoobQUI::Handlers::SafeRequestLog.new] of ::HTTP::Handler, last)
    context = ::HTTP::Server::Context.new(::HTTP::Request.new(method, target), ::HTTP::Server::Response.new(IO::Memory.new))
    line = ""
    Log.capture("") do |logs|
      begin
        chain.call(context)
      rescue ex
        raise ex unless raises
      end
      line = logs.@entries.map(&.message).find!(&.includes?(%("event":"request")))
    end
    line
  end
end

private alias SG = SdkGateSpec

describe JoobQUI::Handlers::SdkGate do
  it "guards /api/v1/sdk/* and nothing else: every other path passes without a token, and is never answered 402" do
    endpoint = SG::Endpoint.new
    client = SG.client(endpoint)
    SG.with_settings({"JOOBQUI_SDK_TOKEN" => nil.as(String?)}) do
      %w[/api/v1/queues /api/v1/settings /api/v1/sdkother /ui/index.html /metrics].each do |path|
        passed = client.get(path)
        {path, passed.status_code}.should eq({path, 200})
        passed.headers["X-JoobQ-Server"]?.should be_nil
      end
      endpoint.calls.should eq(5)
      endpoint.principals.compact.should be_empty # it names no caller outside the gateway
      %w[/api/v1/sdk/probe /api/v1/sdk].each { |path| client.get(path).status_code.should eq(503) }
      endpoint.calls.should eq(5)
    end
  ensure
    client.try(&.close)
  end

  it "lets anyone read the gateway's description, and only read it" do
    endpoint = SG::Endpoint.new
    client = SG.client(endpoint)
    SG.with_settings({"JOOBQUI_SDK_TOKEN" => SG::TOKEN} of String => String?) do
      client.get("/api/v1/sdk/openapi.json").status_code.should eq(200)
      endpoint.calls.should eq(1)
      client.post("/api/v1/sdk/openapi.json", body: "{}", headers: HTTP::Headers{"Content-Type" => "application/json"}).status_code.should eq(401)
      endpoint.calls.should eq(1)
    end
  ensure
    client.try(&.close)
  end

  it "answers 503 sdk_token_not_configured while the server has no token, in the API's error envelope" do
    endpoint = SG::Endpoint.new
    client = SG.client(endpoint)
    [nil, "", "   "].each do |unset|
      SG.with_settings({"JOOBQUI_SDK_TOKEN" => unset.as(String?)}) do
        refused = client.get("/api/v1/sdk/probe", headers: SG.sdk("python/0.9.0"))
        refused.status_code.should eq(503)
        refused.headers["Cache-Control"].should eq("no-store")
        refused.headers["Content-Type"].should start_with("application/json")
        refused.headers["X-JoobQ-Server"]?.should be_nil
        jq = JoobQUI::Api::ErrorCodes.jq("sdk_token_not_configured").not_nil!
        JSON.parse(refused.body).should eq(JSON.parse({error: {code: "sdk_token_not_configured", jq_code: jq, docs_url: JoobQUI::Api::ErrorCodes.docs_url(jq),
                                                               message: "JOOBQUI_SDK_TOKEN is not configured on this self-hosted instance."}}.to_json))
      end
    end
    endpoint.calls.should eq(0)
  ensure
    client.try(&.close)
  end

  it "answers 401 sdk_token_required to a missing, wrong, shorter, longer or differently presented token" do
    endpoint = SG::Endpoint.new
    client = SG.client(endpoint)
    SG.with_settings({"JOOBQUI_SDK_TOKEN" => " #{SG::TOKEN} "} of String => String?) do
      [nil, "Bearer wrong", "Bearer #{SG::TOKEN[1..]}", "Bearer #{SG::TOKEN}x", "Bearer #{"u" * 40}", "Basic #{SG::TOKEN}", SG::TOKEN, "bearer #{SG::TOKEN}"].each do |authorization|
        headers = authorization ? HTTP::Headers{"Authorization" => authorization} : HTTP::Headers.new
        denied = client.get("/api/v1/sdk/probe", headers: headers)
        {authorization, denied.status_code}.should eq({authorization, 401})
        denied.headers["Cache-Control"].should eq("no-store")
        denied.headers["X-JoobQ-Server"]?.should be_nil
        error = JSON.parse(denied.body)["error"]
        {error["code"].as_s, error["jq_code"].as_s, error["docs_url"].as_s}.should eq(
          {"sdk_token_required", JoobQUI::Api::ErrorCodes.jq("sdk_token_required"), "https://azutoolkit.org/docs/joobqui/reference/error-codes##{JoobQUI::Api::ErrorCodes.jq("sdk_token_required")}"})
        denied.body.should_not contain(SG::TOKEN)
      end
      endpoint.calls.should eq(0)
      # The configured value is trimmed, and so is the one sent.
      client.get("/api/v1/sdk/probe", headers: HTTP::Headers{"Authorization" => "Bearer  #{SG::TOKEN} "}).status_code.should eq(200)
      client.post("/api/v1/sdk/jobs", body: "{}", headers: SG.sdk(nil).merge!(HTTP::Headers{"Content-Type" => "application/json"})).status_code.should eq(200)
      endpoint.calls.should eq(2)
    end
  ensure
    client.try(&.close)
  end

  it "hands the gateway its caller: the SDK worker, an operator, by token and not by session" do
    endpoint = SG::Endpoint.new
    client = SG.client(endpoint)
    SG.with_settings({"JOOBQUI_SDK_TOKEN" => SG::TOKEN} of String => String?) do
      client.get("/api/v1/sdk/probe", headers: SG.sdk(nil)).status_code.should eq(200)
      principal = endpoint.principals.last.not_nil!
      {principal.name, principal.role, principal.cookie, principal.env}.should eq({"sdk-worker", JoobQUI::Api::Role::Operator, false, true})
    end
  ensure
    client.try(&.close)
  end

  it "names its version on authenticated SDK calls only, and warns once about an older SDK" do
    client = SG.client
    SG.with_settings({"JOOBQUI_SDK_TOKEN" => SG::TOKEN} of String => String?) do
      old = SG.sdk("gatespec/0.0.1")
      Log.capture("joobqui.api") do |logs|
        2.times { client.get("/api/v1/sdk/probe", headers: old).headers["X-JoobQ-Server"]?.should eq(JoobQUI::VERSION) }
        logs.@entries.count(&.message.includes?("SDK gatespec 0.0.1")).should eq(1)
      end
      # The server's own version, an unnamed SDK and a garbled header are served and say nothing.
      Log.capture("joobqui.api") do |logs|
        ["gatespec/#{JoobQUI::VERSION}", nil, "garbled"].each do |header|
          served = client.get("/api/v1/sdk/probe", headers: SG.sdk(header))
          served.status_code.should eq(200)
          served.headers["X-JoobQ-Server"]?.should eq(JoobQUI::VERSION)
        end
        logs.@entries.select(&.message.includes?("older than the server")).should be_empty
      end
      denied = client.get("/api/v1/sdk/probe", headers: HTTP::Headers{"Authorization" => "Bearer wrong"})
      denied.status_code.should eq(401)
      denied.headers["X-JoobQ-Server"]?.should be_nil
    end
  ensure
    client.try(&.close)
  end

  it "refuses an SDK below JOOBQUI_SDK_MIN_VERSION with 426 before the gateway, and only when the minimum is set and valid" do
    endpoint = SG::Endpoint.new
    client = SG.client(endpoint)
    begin
      JoobQUI::Settings::Live.replace({"JOOBQUI_SDK_TOKEN" => SG::TOKEN, "JOOBQUI_SDK_MIN_VERSION" => " 0.7.1 "} of String => String?)
      old = client.get("/api/v1/sdk/probe", headers: SG.sdk("python/0.7.0"))
      old.status_code.should eq(426)
      old.headers["X-JoobQ-Server"]?.should eq(JoobQUI::VERSION)
      old.headers["Cache-Control"].should eq("no-store")
      jq = JoobQUI::Api::ErrorCodes.jq("sdk_too_old").not_nil!
      JSON.parse(old.body).should eq(JSON.parse({error: {code: "sdk_too_old", jq_code: jq, docs_url: JoobQUI::Api::ErrorCodes.docs_url(jq),
                                                         message: "joobq python 0.7.0 is older than the oldest this server supports (0.7.1); upgrade to #{JoobQUI::VERSION} or later",
                                                         details: {min: "0.7.1", server: JoobQUI::VERSION, sdk: "0.7.0"}}}.to_json))
      endpoint.calls.should eq(0)
      ["python/0.7.1", "go/0.10.0", nil, "python/0.7", "garbled"].each do |header|
        client.get("/api/v1/sdk/probe", headers: SG.sdk(header)).status_code.should eq(200)
      end
      endpoint.calls.should eq(5)
      # The token is checked first: an old SDK without it learns nothing about the minimum.
      client.get("/api/v1/sdk/probe", headers: HTTP::Headers{"X-JoobQ-SDK" => "python/0.0.1"}).status_code.should eq(401)

      JoobQUI::Settings::Live.replace({"JOOBQUI_SDK_TOKEN" => SG::TOKEN, "JOOBQUI_SDK_MIN_VERSION" => nil} of String => String?)
      client.get("/api/v1/sdk/probe", headers: SG.sdk("python/0.0.1")).status_code.should eq(200)
      Log.capture("joobqui.api") do |logs|
        JoobQUI::Settings::Live.replace({"JOOBQUI_SDK_TOKEN" => SG::TOKEN, "JOOBQUI_SDK_MIN_VERSION" => "v9.0-gatespec"} of String => String?)
        2.times { client.get("/api/v1/sdk/probe", headers: SG.sdk("python/0.0.1")).status_code.should eq(200) }
        logs.@entries.count(&.message.includes?("JOOBQUI_SDK_MIN_VERSION")).should eq(1)
      end
      endpoint.calls.should eq(8)
    ensure
      client.close
      JoobQUI::Settings::Live.reset
    end
  end

  it "applies a changed token and minimum to the next call, without a restart" do
    endpoint = SG::Endpoint.new
    client = SG.client(endpoint)
    begin
      JoobQUI::Settings::Live.replace({"JOOBQUI_SDK_TOKEN" => SG::TOKEN} of String => String?)
      client.get("/api/v1/sdk/probe", headers: SG.sdk(nil)).status_code.should eq(200)
      JoobQUI::Settings::Live.replace({"JOOBQUI_SDK_TOKEN" => "n" * 40} of String => String?)
      client.get("/api/v1/sdk/probe", headers: SG.sdk(nil)).status_code.should eq(401)
      client.get("/api/v1/sdk/probe", headers: SG.sdk(nil, "Bearer #{"n" * 40}")).status_code.should eq(200)
      JoobQUI::Settings::Live.replace({"JOOBQUI_SDK_TOKEN" => nil.as(String?)})
      client.get("/api/v1/sdk/probe", headers: SG.sdk(nil, "Bearer #{"n" * 40}")).status_code.should eq(503)
    ensure
      client.close
      JoobQUI::Settings::Live.reset
    end
  end
end

describe JoobQUI::Handlers::SafeRequestLog do
  it "logs the method, the status and the time taken, and nothing of the address" do
    line = SG.logged("GET", "/api/v1/sso/callback?code=sso-code-very-secret&state=abc", 302)
    event = JSON.parse(line)
    event.as_h.keys.sort.should eq(%w[duration_ms event method status])
    {event["event"].as_s, event["method"].as_s, event["status"].as_i}.should eq({"request", "GET", 302})
    event["duration_ms"].as_f.should be >= 0.0
    line.should_not contain("sso-code-very-secret")
    line.should_not contain("callback")
  end

  it "logs a request the application failed on, and lets the failure through" do
    line = SG.logged("POST", "/api/v1/session?token=very-secret-token", 500, raises: true)
    event = JSON.parse(line)
    {event["event"].as_s, event["method"].as_s, event["status"].as_i}.should eq({"request", "POST", 500})
    line.should_not contain("very-secret-token")
  end
end
