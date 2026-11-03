require "spec"
require "../../src/services/api"
require "../../src/handlers/operations_gate"
require "azu/testing"

module OperationsGateSpec
  # What stands behind the gate: reached only by a call the gate does not answer itself.
  class Behind
    include HTTP::Handler

    def call(context : HTTP::Server::Context) : Nil
      context.response.status_code = 299
      context.response.print "behind the gate"
    end
  end
end

describe JoobQUI::Operations::Gate do
  org, env = UUID.random, UUID.random
  key = "a" * 64

  build = ->(grants : JoobQUI::Operations::Grants) do
    gate = JoobQUI::Operations::Gate.new(grants, org, env)
    Azu::Testing::Client.new(Azu::App.new, [gate, OperationsGateSpec::Behind.new] of HTTP::Handler)
  end

  grant = ->(grants : JoobQUI::Operations::Grants, method : String, target : String) do
    claims = JoobQUI::Operations::Claims.new(org, env, "fleet", "viewer", false, method, target, "")
    HTTP::Headers{JoobQUI::Operations::Grants::HEADER => grants.sign(claims)}
  end

  it "answers the licence route itself, as JSON" do
    grants = JoobQUI::Operations::Grants.new(key)
    client = build.call(grants)
    begin
      response = client.get("/api/v1/license", headers: grant.call(grants, "GET", "/api/v1/license"))
      response.status_code.should eq(200)
      response.headers["Content-Type"].should start_with("application/json")
      JSON.parse(response.body).should eq(JSON.parse(%({"shared_login":true,"configured":true})))
    ensure
      client.close
    end
  end

  it "answers the telemetry route itself with the five queue counters" do
    grants = JoobQUI::Operations::Grants.new(key)
    client = build.call(grants)
    begin
      response = client.get("/internal/telemetry", headers: grant.call(grants, "GET", "/internal/telemetry"))
      response.status_code.should eq(200)
      response.headers["Content-Type"].should start_with("application/json")
      JSON.parse(response.body).as_h.keys.sort!.should eq(%w[completed_total dead delayed processed_total retries_total])
    ensure
      client.close
    end
  end

  it "hands every other allowed call to the handler behind it" do
    grants = JoobQUI::Operations::Grants.new(key)
    client = build.call(grants)
    begin
      response = client.get("/api/v1/queues", headers: grant.call(grants, "GET", "/api/v1/queues"))
      response.status_code.should eq(299)
      response.body.should eq("behind the gate")
    ensure
      client.close
    end
  end

  it "refuses a call without a valid grant, and hides routes that are not operational" do
    grants = JoobQUI::Operations::Grants.new(key)
    client = build.call(grants)
    begin
      refused = client.get("/internal/telemetry")
      refused.status_code.should eq(401)
      refused.body.should contain("invalid_operations_grant")
      client.get("/api/v1/users", headers: grant.call(grants, "GET", "/api/v1/users")).status_code.should eq(404)
    ensure
      client.close
    end
  end
end
