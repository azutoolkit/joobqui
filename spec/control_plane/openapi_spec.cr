require "spec"
require "../../src/cli/control_plane_cli"
require "../../src/services/api"

private def canonical_json(node : JSON::Any, builder : JSON::Builder) : Nil
  if hash = node.as_h?
    builder.object do
      hash.keys.sort!.each do |key|
        builder.string(key)
        canonical_json(hash[key], builder)
      end
    end
  elsif list = node.as_a?
    builder.array { list.each { |item| canonical_json(item, builder) } }
  else
    node.to_json(builder)
  end
end

private def render_canonical(node : JSON::Any) : String
  JSON.build(indent: 2) { |builder| canonical_json(node, builder) } + "\n"
end

private def collect_refs(node : JSON::Any, found = [] of String) : Array(String)
  if hash = node.as_h?
    hash.each { |key, value| key == "$ref" ? found << value.as_s : collect_refs(value, found) }
  elsif list = node.as_a?
    list.each { |value| collect_refs(value, found) }
  end
  found
end

private def resolve_ref(document : JSON::Any, ref : String) : JSON::Any?
  return unless ref.starts_with?("#/")
  ref[2..].split('/').reduce(document.as_h? ? document : nil) { |node, key| node.try(&.as_h?).try(&.[key]?) }
end

describe "JoobQUI::ControlPlane.openapi_document" do
  it "generates a canonical OpenAPI 3.1.0 document matching src/services/control_plane/openapi.json" do
    doc = JoobQUI::ControlPlane.openapi_document
    body = JSON.parse(doc.to_json)

    body["openapi"].as_s.should eq("3.1.0")
    body["info"]["title"].as_s.should eq("JoobQUI tenant API")
    body["info"]["version"].as_s.should eq("1.0.0")
    body["info"]["description"].as_s.should contain("Multi-tenant SaaS control plane")

    checked_in = File.expand_path("../../src/services/control_plane/openapi.json", __DIR__)
    File.exists?(checked_in).should be_true
    File.read(checked_in).should eq(doc.to_json(pretty: true) + "\n")
  end

  it "gives every operation a summary, unique operationId, resolvable $refs, and security metadata" do
    body = JSON.parse(JoobQUI::ControlPlane.openapi_document.to_json)
    ids = Set(String).new

    body["paths"].as_h.each do |path, methods|
      methods.as_h.each do |verb, op|
        id = op["operationId"]?.try(&.as_s) || raise "#{verb.upcase} #{path} has no operationId"
        ids.add?(id).should be_true, "duplicate operationId #{id} on #{verb.upcase} #{path}"

        summary = op["summary"]?.try(&.as_s) || ""
        summary.empty?.should be_false, "#{verb.upcase} #{path} has no summary"

        op["security"]?.should_not be_nil, "#{verb.upcase} #{path} has no security array"
      end
    end

    refs = collect_refs(body)
    refs.empty?.should be_false
    refs.each do |ref|
      resolve_ref(body, ref).should_not be_nil, "Unresolved $ref #{ref}"
    end
  end

  it "describes typed JSON responses in components.schemas" do
    body = JSON.parse(JoobQUI::ControlPlane.openapi_document.to_json)
    schemas = body["components"]["schemas"].as_h

    %w[
      OrganizationList
      EnvironmentPage
      FleetSummary
      JobEnqueued
      EnvironmentProbeResult
      EnvironmentOnboarded
      OperationsPage
      MemberPage
      AuditPage
      SettingsView
      SecurityView
      CreatedToken
      AlertRulePage
      Capabilities
      MfaStatus
      MfaSetup
      MfaRecoveryCodes
      ClientList
      ClientCreated
      ClientRotated
      LicensingStatus
      LicensingUrl
      LicensingRegistered
      LicensingAuthorization
      LicensingRedirect
      OAuthTokenResponse
      OAuthIntrospectResponse
      OAuthRevokeResponse
      OidcUserInfoResponse
      OidcDiscoveryMetadata
      JwksDocument
    ].each do |schema_name|
      full_name = "JoobQUI.ControlPlane.Views.#{schema_name}"
      schemas.has_key?(full_name).should be_true, "Missing schema #{full_name} in components.schemas"
    end
  end

  it "generates the Console API (/api/v1) canonical OpenAPI 3.1.0 document matching spec/golden/openapi.json" do
    doc = JoobQUI::Api::Server.openapi_document("spec")
    body = JSON.parse(doc.to_json)

    body["openapi"].as_s.should eq("3.1.0")
    body["info"]["title"].as_s.should eq("JoobQUI API")
    body["info"]["version"].as_s.should eq("spec")
    body["servers"][0]["url"].as_s.should eq("/api/v1")

    checked_in = File.expand_path("../../spec/golden/openapi.json", __DIR__)
    File.exists?(checked_in).should be_true
    File.read(checked_in).should eq(render_canonical(body))
  end
end
