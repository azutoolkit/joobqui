require "./access_support"

private alias Api = JoobQUI::Api

# Every `$ref` found anywhere in the document.
private def refs(node : JSON::Any, found = [] of String) : Array(String)
  if hash = node.as_h?
    hash.each { |key, value| key == "$ref" ? found << value.as_s : refs(value, found) }
  elsif list = node.as_a?
    list.each { |value| refs(value, found) }
  end
  found
end

private def resolve(document : JSON::Any, ref : String) : JSON::Any?
  return unless ref.starts_with?("#/")

  ref[2..].split('/').reduce(document.as_h? ? document : nil) { |node, key| node.try(&.as_h?).try(&.[key]?) }
end

private def operations(document : JSON::Any) : Array({String, String, JSON::Any})
  found = [] of {String, String, JSON::Any}
  document["paths"].as_h.each do |path, item|
    item.as_h.each { |method, operation| found << {method, path, operation} }
  end
  found
end

# `/queues/{name}/pause` and `/queues/:name/pause` both become `/queues/{}/pause`: Azu names a path's parameters once, from the
# first route that has the path.
private def shape(path : String) : String
  path.gsub(/[:{]\w+\}?/, "{}")
end

private SCHEMA = "#/components/schemas/JoobQUI.Api."

describe "the OpenAPI description" do
  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    AccessSpec.reset
  end

  # Fetched without any credentials: it describes routes, not data.
  document = -> { ApiSpec.get("/api/v1/openapi.json", headers: {} of String => String, on: AccessSpec.api).json }

  it "is public, and is an OpenAPI 3.1 document with the required top-level keys" do
    reply = ApiSpec.get("/api/v1/openapi.json", headers: {} of String => String, on: AccessSpec.api)

    reply.status.should eq(200)
    reply.headers["Content-Type"].should start_with("application/json")
    body = reply.json
    body["openapi"].as_s.should eq("3.1.0")
    body["info"]["title"].as_s.should_not be_empty
    body["info"]["version"].as_s.should eq("spec")
    body["servers"][0]["url"].as_s.should eq("/api/v1")
    %w[paths components].each { |key| body[key]?.should_not be_nil }
    %w[schemas responses securitySchemes].each { |key| body["components"][key]?.should_not be_nil }
  end

  it "describes exactly the registered routes, each with the role the router demands" do
    entries = ApiSpec.entries(AccessSpec.api.router)
    described = operations(document.call)

    described.size.should eq(entries.size)
    entries.each do |entry|
      match = described.find { |(method, path, _)| method == entry.method.downcase && shape(path.lchop("/api/v1")) == shape(entry.pattern) }
      match.should_not be_nil
      operation = match.not_nil![2]
      if Api::Handler::PUBLIC.includes?("#{entry.method} #{entry.pattern}")
        operation["security"].as_a.should be_empty
      else
        operation["x-required-role"].as_s.should eq(entry.role)
      end
    end
  end

  it "has a summary for every registered route" do
    missing = ApiSpec.entries(AccessSpec.api.router).select { |entry| entry.summary.to_s.strip.empty? }.map { |entry| "#{entry.method} #{entry.pattern}" }

    missing.should eq([] of String)
  end

  it "keeps the public and enrolment lists in step with what the endpoints declare" do
    routes = AccessSpec.api.router.route_table.select { |route| route.pattern.starts_with?("/api/v1/") }
    label = ->(route : Azu::Router::RouteEntry) { "#{route.method.to_s.upcase} #{route.pattern.lchop("/api/v1")}" }

    routes.select(&.public?).map(&label).uniq!.sort!.should eq(Api::Handler::PUBLIC.select { |entry| routes.any? { |route| label.call(route) == entry } }.sort!)
    routes.select(&.enrolment_exempt?).map(&label).uniq!.sort!.should eq(Api::Handler::ENROLMENT.select { |entry| routes.any? { |route| label.call(route) == entry } }.sort!)
  end

  it "is structurally valid: unique operation ids, resolvable references, declared path parameters, known security schemes" do
    body = document.call
    ids = [] of String
    operations(body).each do |(method, path, operation)|
      label = "#{method.upcase} #{path}"
      operation["summary"].as_s.should_not be_empty
      operation["responses"].as_h.should_not be_empty
      ids << operation["operationId"].as_s

      declared = (operation["parameters"]?.try(&.as_a) || [] of JSON::Any).select { |p| p["in"].as_s == "path" }.map { |p| p["name"].as_s }
      in_path = path.scan(/\{(\w+)\}/).map(&.[1])
      {label, declared.sort}.should eq({label, in_path.sort})
      (operation["parameters"]?.try(&.as_a) || [] of JSON::Any).select { |p| p["in"].as_s == "path" }.all? { |p| p["required"].as_bool }.should be_true

      operation["responses"].as_h.each_key { |code| code.to_i?.should_not be_nil }
      schemes = body["components"]["securitySchemes"].as_h
      operation["security"].as_a.each { |requirement| requirement.as_h.each_key { |name| schemes.has_key?(name).should be_true } }
    end
    ids.uniq.size.should eq(ids.size)

    unresolved = refs(body).reject { |ref| resolve(body, ref) }
    unresolved.should eq([] of String)
    refs(body).should_not be_empty
  end

  it "describes the security: a bearer token, and nothing for the public routes" do
    body = document.call
    body["components"]["securitySchemes"]["bearerAuth"]["scheme"].as_s.should eq("bearer")

    body["paths"]["/api/v1/queues"]["get"]["security"].as_a.map(&.as_h.keys).should eq([["bearerAuth"]])
    body["paths"]["/api/v1/queues/{name}/pause"]["post"]["security"].as_a.map(&.as_h.keys).should eq([["bearerAuth"]])
    body["paths"]["/api/v1/capabilities"]["get"]["security"].as_a.should be_empty
    body["paths"]["/api/v1/openapi.json"]["get"]["security"].as_a.should be_empty
    body["paths"]["/api/v1/tokens"]["get"]["x-required-role"].as_s.should eq("admin")
  end

  it "describes the common error envelope and uses it for the failures" do
    body = document.call
    envelope = body["components"]["schemas"]["Azu.ErrorEnvelope"]
    envelope["properties"]["error"]["required"].as_a.map(&.as_s).should contain("code")
    body["components"]["responses"]["Forbidden"]["content"]["application/json"]["schema"]["$ref"].as_s.should eq("#/components/schemas/Azu.ErrorEnvelope")

    pause = body["paths"]["/api/v1/queues/{name}/pause"]["post"]["responses"]
    pause["204"]?.should_not be_nil
    pause["404"]["$ref"].as_s.should eq("#/components/responses/NotFound")
    pause["401"]?.should_not be_nil
    body["paths"]["/api/v1/capabilities"]["get"]["responses"]["401"]?.should be_nil
  end

  it "derives the response schemas from the views, so a field cannot be missing" do
    schemas = document.call["components"]["schemas"]

    queue = schemas["JoobQUI.Api.Views.Queue"]
    queue["properties"].as_h.keys.sort!.should eq(%w[name size processing dead workers_total workers_running concurrency paused throttle throughput].sort!)
    queue["properties"]["size"]["format"].as_s.should eq("int64")
    schemas["JoobQUI.Api.Views.Items.JoobQUI.Api.Views.Queue"]["properties"]["items"]["items"]["$ref"].as_s.should eq("#{SCHEMA}Views.Queue".sub("JoobQUI.Api.", "JoobQUI.Api."))
    schemas["JoobQUI.Api.Views.WorkflowDetail"]["properties"]["steps"]["items"]["$ref"].as_s.should eq("#/components/schemas/JoobQUI.Api.Views.Step")
    schemas["JoobQUI.Api.Views.Telemetry"]["required"].as_a.map(&.as_s).should_not contain("queue") # omitted when null, so not required
  end

  it "covers session, queues, dlq, workflows, jobs, schedules, tokens and users with bodies and answers" do
    paths = document.call["paths"]

    answer = ->(path : String, method : String, status : String) { paths["/api/v1#{path}"][method]["responses"][status]["content"]["application/json"]["schema"] }
    answer.call("/session", "get", "200")["$ref"].as_s.should eq("#{SCHEMA}Views.Session")
    answer.call("/queues", "get", "200")["$ref"].as_s.should eq("#{SCHEMA}Views.Items.JoobQUI.Api.Views.Queue")
    answer.call("/dlq", "get", "200")["$ref"].as_s.should eq("#{SCHEMA}Views.Page.JoobQUI.Api.Views.DeadLetter")
    answer.call("/workflows/{id}", "get", "200")["$ref"].as_s.should eq("#{SCHEMA}Views.WorkflowDetail")
    answer.call("/jobs/{jid}", "get", "200")["$ref"].as_s.should eq("#{SCHEMA}Views.Job")
    answer.call("/schedules", "get", "200")["$ref"].as_s.should eq("#{SCHEMA}Views.Items.JoobQUI.Api.Views.Schedule")
    answer.call("/tokens", "post", "201")["$ref"].as_s.should eq("#{SCHEMA}CreatedToken")
    answer.call("/users", "get", "200")["$ref"].as_s.should eq("#{SCHEMA}Views.Page.JoobQUI.Api.Member")

    body = ->(path : String, method : String) { paths["/api/v1#{path}"][method]["requestBody"]["content"]["application/json"]["schema"] }
    body.call("/session", "post")["properties"].as_h.keys.sort!.should eq(%w[password user])
    body.call("/dlq/redrive", "post")["properties"].as_h.has_key?("jids").should be_true
    body.call("/tokens", "post")["required"].as_a.map(&.as_s).should contain("name")
    paths["/api/v1/queues/{name}/pause"]["post"]["responses"]["204"]?.should_not be_nil
  end
end
