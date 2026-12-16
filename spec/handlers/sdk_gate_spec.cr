require "spec"
require "log/spec"
require "../api/route_support"
require "../../src/services/api"
require "azu/testing"

# The SDK gateway's token check (`Handlers::SdkGate`), in front of a probe endpoint at `/api/v1/sdk/probe`. The gate is
# the only thing between a caller and the gateway: there is no licence to hold, so it must refuse on the token alone.
module SdkGateSpec
  # What stands behind the gate: counts the calls that got through.
  class Probe
    include Azu::Routable
    class_property calls = 0

    def call(context : ::HTTP::Server::Context)
      Probe.calls += 1
      context.response.content_type = "application/json"
      context.response << "{}"
    end
  end

  TOKEN  = "t" * 40
  BEARER = "Bearer #{TOKEN}"

  def self.client : Azu::Testing::Client
    Probe.calls = 0
    app = Azu::App.new
    app.router.get("/api/v1/sdk/probe", Probe.new)
    app.router.get("/api/v1/queues", Probe.new)
    Azu::Testing::Client.new(app, [JoobQUI::Handlers::SdkGate.new] of ::HTTP::Handler)
  end

  def self.sdk(version : String?) : HTTP::Headers
    version ? HTTP::Headers{"Authorization" => BEARER, "X-JoobQ-SDK" => version} : HTTP::Headers{"Authorization" => BEARER}
  end

  def self.code(response) : String
    JSON.parse(response.body)["error"]["code"].as_s
  end
end

describe JoobQUI::Handlers::SdkGate do
  after_each { JoobQUI::Settings::Live.reset }

  it "answers 503 sdk_token_not_configured while the server has no JOOBQUI_SDK_TOKEN" do
    client = SdkGateSpec.client
    JoobQUI::Settings::Live.replace({"JOOBQUI_SDK_TOKEN" => nil} of String => String?)
    refused = client.get("/api/v1/sdk/probe", headers: SdkGateSpec.sdk(nil))
    {refused.status_code, SdkGateSpec.code(refused)}.should eq({503, "sdk_token_not_configured"})
    SdkGateSpec::Probe.calls.should eq(0)
  ensure
    client.try(&.close)
  end

  it "answers 401 sdk_token_required to a missing or wrong token, with the code's JQ code, and serves the right one" do
    client = SdkGateSpec.client
    JoobQUI::Settings::Live.replace({"JOOBQUI_SDK_TOKEN" => SdkGateSpec::TOKEN} of String => String?)
    [HTTP::Headers.new, HTTP::Headers{"Authorization" => "Bearer wrong"}, HTTP::Headers{"Authorization" => SdkGateSpec::TOKEN}].each do |headers|
      denied = client.get("/api/v1/sdk/probe", headers: headers)
      denied.status_code.should eq(401)
      denied.headers["X-JoobQ-Server"]?.should be_nil
      error = JSON.parse(denied.body)["error"]
      jq = JoobQUI::Api::ErrorCodes.jq("sdk_token_required")
      {error["code"].as_s, error["jq_code"].as_s, error["docs_url"].as_s}.should eq({"sdk_token_required", jq, "https://joobq.io/errors/#{jq}"})
    end
    SdkGateSpec::Probe.calls.should eq(0)
    served = client.get("/api/v1/sdk/probe", headers: SdkGateSpec.sdk(nil))
    {served.status_code, served.headers["X-JoobQ-Server"]?, SdkGateSpec::Probe.calls}.should eq({200, JoobQUI::VERSION, 1})
  ensure
    client.try(&.close)
  end

  it "asks no token outside /api/v1/sdk: the console's API authenticates its own callers" do
    client = SdkGateSpec.client
    JoobQUI::Settings::Live.replace({"JOOBQUI_SDK_TOKEN" => nil} of String => String?)
    passed = client.get("/api/v1/queues")
    {passed.status_code, passed.headers["Referrer-Policy"]?, SdkGateSpec::Probe.calls}.should eq({200, "no-referrer", 1})
  ensure
    client.try(&.close)
  end

  it "warns once about an SDK older than the server" do
    client = SdkGateSpec.client
    JoobQUI::Settings::Live.replace({"JOOBQUI_SDK_TOKEN" => SdkGateSpec::TOKEN} of String => String?)
    Log.capture("joobqui.api") do |logs|
      2.times { client.get("/api/v1/sdk/probe", headers: SdkGateSpec.sdk("gatespec/0.0.1")).status_code.should eq(200) }
      logs.@entries.count(&.message.includes?("SDK gatespec 0.0.1")).should eq(1)
    end
  ensure
    client.try(&.close)
  end

  it "refuses an SDK below JOOBQUI_SDK_MIN_VERSION with 426 before the gateway, and only when the minimum is set and valid" do
    client = SdkGateSpec.client
    JoobQUI::Settings::Live.replace({"JOOBQUI_SDK_TOKEN" => SdkGateSpec::TOKEN, "JOOBQUI_SDK_MIN_VERSION" => " 0.7.1 "} of String => String?)
    old = client.get("/api/v1/sdk/probe", headers: SdkGateSpec.sdk("python/0.7.0"))
    old.status_code.should eq(426)
    old.headers["X-JoobQ-Server"]?.should eq(JoobQUI::VERSION)
    jq = JoobQUI::Api::ErrorCodes.jq("sdk_too_old").not_nil!
    JSON.parse(old.body).should eq(JSON.parse({error: {code: "sdk_too_old", jq_code: jq, docs_url: JoobQUI::Api::ErrorCodes.docs_url(jq),
                                                       message: "joobq python 0.7.0 is older than the oldest this server supports (0.7.1); upgrade to #{JoobQUI::VERSION} or later",
                                                       details: {min: "0.7.1", server: JoobQUI::VERSION, sdk: "0.7.0"}}}.to_json))
    SdkGateSpec::Probe.calls.should eq(0)
    ["python/0.7.1", "go/0.10.0", nil, "python/0.7", "garbled"].each do |header|
      client.get("/api/v1/sdk/probe", headers: SdkGateSpec.sdk(header)).status_code.should eq(200)
    end
    SdkGateSpec::Probe.calls.should eq(5)
    client.get("/api/v1/sdk/probe", headers: HTTP::Headers{"X-JoobQ-SDK" => "python/0.0.1"}).status_code.should eq(401)

    JoobQUI::Settings::Live.replace({"JOOBQUI_SDK_TOKEN" => SdkGateSpec::TOKEN, "JOOBQUI_SDK_MIN_VERSION" => nil} of String => String?)
    client.get("/api/v1/sdk/probe", headers: SdkGateSpec.sdk("python/0.0.1")).status_code.should eq(200)
    Log.capture("joobqui.api") do |logs|
      JoobQUI::Settings::Live.replace({"JOOBQUI_SDK_TOKEN" => SdkGateSpec::TOKEN, "JOOBQUI_SDK_MIN_VERSION" => "v9.0-gatespec"} of String => String?)
      2.times { client.get("/api/v1/sdk/probe", headers: SdkGateSpec.sdk("python/0.0.1")).status_code.should eq(200) }
      logs.@entries.count(&.message.includes?("JOOBQUI_SDK_MIN_VERSION")).should eq(1)
    end
  ensure
    client.try(&.close)
  end
end
