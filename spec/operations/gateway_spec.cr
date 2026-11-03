require "spec"
require "../../src/services/control_plane/api"

module GatewaySpec
  alias CP = JoobQUI::ControlPlane
  alias T = JoobQPro::Tenancy

  class Auth < CP::Authenticator
    def authenticate(token : String, organization : String?) : CP::Principal?
      nil
    end
  end

  class Directory < T::Directory
    property environment : T::Environment

    def initialize(@environment); end

    def find(scope : T::Scope) : T::Environment?
      @environment
    end

    def list(organization_id : UUID) : Array(T::Environment)
      [@environment]
    end
  end

  class Audit < T::AuditStore
    getter calls = 0

    def append(organization_id : UUID, actor : String, action : String, outcome : String, environment_id : UUID? = nil, job_id : UUID? = nil) : Nil
      @calls += 1
    end
  end

  class Services < CP::OperationsServices
    def initialize(@service : CP::OperationsService); end

    def find(org : UUID, env : UUID) : CP::OperationsService?
      @service
    end
  end

  def self.call(gateway, principal, env, path, method = "GET")
    io = IO::Memory.new
    context = HTTP::Server::Context.new(HTTP::Request.new(method, "/v1/environments/#{env}/console#{path}"), HTTP::Server::Response.new(io))
    context.joobqui_principal = principal
    gateway.call(context)
  end
end

describe JoobQUI::ControlPlane::OperationsGateway do
  org, env = UUID.random, UUID.random
  directory = GatewaySpec::Directory.new(GatewaySpec::T::Environment.new(env, org, "test", "Test", "sealed", 1_i64, "connected", "{}"))
  audit = GatewaySpec::Audit.new
  services = GatewaySpec::Services.new(GatewaySpec::CP::OperationsService.new(org, env, "https://unreachable.invalid", "a" * 64))
  gateway = GatewaySpec::CP::OperationsGateway.new(services, directory, GatewaySpec::Auth.new, audit)
  viewer = GatewaySpec::CP::Principal.new(org, 1_i64, GatewaySpec::T::Role::Viewer)

  it "refuses missing identities and mismatched directory scopes before any upstream request" do
    expect_raises(GatewaySpec::CP::ApiFailure, "unauthenticated") { GatewaySpec.call(gateway, nil, env, "/api/v1/queues") }
    foreign = GatewaySpec::CP::Principal.new(UUID.random, 1_i64, GatewaySpec::T::Role::Admin)
    expect_raises(GatewaySpec::CP::ApiFailure, "environment_not_found") { GatewaySpec.call(gateway, foreign, env, "/api/v1/queues") }
    expect_raises(GatewaySpec::CP::ApiFailure, "environment_not_found") { GatewaySpec.call(gateway, viewer, UUID.random, "/api/v1/queues") }
    scoped = GatewaySpec::CP::Principal.new(org, 1_i64, GatewaySpec::T::Role::Admin, UUID.random)
    expect_raises(GatewaySpec::CP::ApiFailure, "environment_not_found") { GatewaySpec.call(gateway, scoped, env, "/api/v1/queues") }
    audit.calls.should eq(0)
  end

  it "blocks viewer writes and private identity endpoints" do
    expect_raises(GatewaySpec::CP::ApiFailure, "forbidden_role") { GatewaySpec.call(gateway, viewer, env, "/api/v1/queues/mail/pause", "POST") }
    %w[/api/v1/users /api/v1/tokens /api/v1/accounts /internal/telemetry /ui/].each do |path|
      expect_raises(GatewaySpec::CP::ApiFailure, "resource_not_found") { GatewaySpec.call(gateway, viewer, env, path) }
    end
    audit.calls.should eq(0)
  end

  it "requires a WebSocket upgrade before opening an upstream stream" do
    expect_raises(GatewaySpec::CP::ApiFailure, "websocket_required") { GatewaySpec.call(gateway, viewer, env, "/api/v1/stream") }
  end
end

describe "Operations response forwarding" do
  it "preserves an empty successful mutation without inventing an error" do
    output = HTTP::Server::Response.new(IO::Memory.new)
    GatewaySpec::CP::OperationsGateway.forward_response(HTTP::Client::Response.new(204), output)
    output.status_code.should eq(204)
  end

  it "streams downloads with truncation metadata but no private cookies or location" do
    io = IO::Memory.new
    output = HTTP::Server::Response.new(io)
    headers = HTTP::Headers{"Content-Type" => "text/csv", "Content-Disposition" => "attachment; filename=queues.csv", "X-Export-Truncated" => "true", "Set-Cookie" => "private-session=secret", "Location" => "https://private.invalid"}
    response = HTTP::Client::Response.new(200, headers: headers, body_io: IO::Memory.new("queue,size\nmail,3\n"))
    GatewaySpec::CP::OperationsGateway.forward_response(response, output)
    output.headers["X-Export-Truncated"].should eq("true")
    output.headers.has_key?("Set-Cookie").should be_false
    output.headers.has_key?("Location").should be_false
    output.close
    io.to_s.should contain("mail,3")
  end
end

describe "Scoped operational payload limits" do
  it "preserves the operational API's 256 KiB limit while native SaaS jobs keep 64 KiB" do
    handler = GatewaySpec::CP::RequestBodyLimiter.new
    body = {input: "x" * 100_000}.to_json
    env = UUID.random
    context = HTTP::Server::Context.new(HTTP::Request.new("POST", "/v1/environments/#{env}/console/api/v1/workflows", HTTP::Headers{"Content-Type" => "application/json"}, body), HTTP::Server::Response.new(IO::Memory.new))
    handler.call(context)
    context.request.body.not_nil!.gets_to_end.should eq(body)
    native = HTTP::Server::Context.new(HTTP::Request.new("POST", "/v1/environments/#{env}/jobs", HTTP::Headers{"Content-Type" => "application/json"}, body), HTTP::Server::Response.new(IO::Memory.new))
    expect_raises(GatewaySpec::CP::ApiFailure, "request_too_large") { handler.call(native) }
  end
end
