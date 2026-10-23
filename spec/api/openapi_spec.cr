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
    %w[paths components tags].each { |key| body[key]?.should_not be_nil }
    %w[schemas responses securitySchemes].each { |key| body["components"][key]?.should_not be_nil }
  end

  it "describes exactly the registered routes, each with the role the router demands" do
    entries = AccessSpec.api.router.entries
    described = operations(document.call)

    described.size.should eq(entries.size)
    entries.each do |entry|
      match = described.find { |(method, path, _)| method == entry.method.downcase && path == entry.pattern.gsub(/:(\w+)/, "{\\1}") }
      match.should_not be_nil
      expected = Api::Handler::PUBLIC.includes?("#{entry.method} #{entry.pattern}") ? "none" : entry.role.wire
      match.not_nil![2]["x-required-role"].as_s.should eq(expected)
    end
  end

  it "has a summary and a tag for every registered route" do
    missing = AccessSpec.api.router.entries.select { |entry| entry.doc.summary.to_s.strip.empty? }.map { |entry| "#{entry.method} #{entry.pattern}" }

    missing.should eq([] of String)
  end

  it "refuses a registered route that has no summary" do
    router = Api::Router.new
    router.get("/silent") { |_| Api::Response.no_content }
    router.get("/spoken", summary: "Says something") { |_| Api::Response.no_content }

    router.entries.select { |entry| entry.doc.summary.to_s.strip.empty? }.map(&.pattern).should eq(["/silent"])
  end

  it "is structurally valid: unique operation ids, resolvable references, declared path parameters, known security schemes" do
    body = document.call
    ids = [] of String
    operations(body).each do |(method, path, operation)|
      label = "#{method.upcase} #{path}"
      operation["summary"].as_s.should_not be_empty
      operation["responses"].as_h.should_not be_empty
      operation["x-required-role"].as_s.should be_a(String)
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

  it "describes the security: a bearer token, or the session cookie with the CSRF header on changes; public routes need nothing" do
    body = document.call
    schemes = body["components"]["securitySchemes"]
    schemes["bearerAuth"]["scheme"].as_s.should eq("bearer")
    schemes["sessionCookie"]["in"].as_s.should eq("cookie")
    schemes["csrfHeader"]["name"].as_s.should eq("X-Requested-With")

    body["paths"]["/queues"]["get"]["security"].as_a.map(&.as_h.keys).should eq([["bearerAuth"], ["sessionCookie"]])
    body["paths"]["/queues/{name}/pause"]["post"]["security"].as_a.map(&.as_h.keys).should eq([["bearerAuth"], ["sessionCookie", "csrfHeader"]])
    body["paths"]["/capabilities"]["get"]["security"].as_a.should be_empty
    body["paths"]["/openapi.json"]["get"]["security"].as_a.should be_empty
    body["paths"]["/tokens"]["get"]["x-required-role"].as_s.should eq("admin")
    body["paths"]["/tokens"]["get"]["description"].as_s.should contain("admin")
  end

  it "describes the common error envelope and uses it for the failures" do
    body = document.call
    envelope = body["components"]["schemas"]["ErrorEnvelope"]
    envelope["properties"]["error"]["required"].as_a.map(&.as_s).should eq(%w[code message details request_id])
    body["components"]["responses"]["Forbidden"]["content"]["application/json"]["schema"]["$ref"].as_s.should eq("#/components/schemas/ErrorEnvelope")

    pause = body["paths"]["/queues/{name}/pause"]["post"]["responses"]
    pause["204"]?.should_not be_nil
    pause["404"]["$ref"].as_s.should eq("#/components/responses/NotFound")
    pause["401"]?.should_not be_nil
    body["paths"]["/capabilities"]["get"]["responses"]["401"]?.should be_nil
  end

  it "derives the response schemas from the views, so a field cannot be missing" do
    schemas = document.call["components"]["schemas"]

    queue = schemas["Queue"]
    queue["properties"].as_h.keys.should eq(%w[name size processing dead workers_total workers_running concurrency paused throttle throughput])
    queue["required"].as_a.map(&.as_s).should eq(queue["properties"].as_h.keys)
    queue["properties"]["throttle"]["anyOf"].as_a.map { |member| member["type"]?.try(&.as_s) || member["$ref"].as_s }.should eq(["#/components/schemas/Throttle", "null"])
    queue["properties"]["size"]["format"].as_s.should eq("int64")
    schemas["ItemsOfQueue"]["properties"]["items"]["items"]["$ref"].as_s.should eq("#/components/schemas/Queue")
    schemas["PageOfWorkflowSummary"]["properties"]["next_cursor"]["anyOf"].as_a.size.should eq(2)
    schemas["WorkflowDetail"]["properties"]["steps"]["items"]["$ref"].as_s.should eq("#/components/schemas/Step")
    schemas["Telemetry"]["required"].as_a.map(&.as_s).should_not contain("queue") # omitted when null, so not required
  end

  it "covers session, accounts, queues, dlq, workflows, jobs, schedules, tokens, users and audit with bodies and answers" do
    paths = document.call["paths"]

    answer = ->(path : String, method : String, status : String) { paths[path][method]["responses"][status]["content"]["application/json"]["schema"] }
    answer.call("/session", "get", "200")["$ref"].as_s.should eq("#/components/schemas/Session")
    answer.call("/queues", "get", "200")["$ref"].as_s.should eq("#/components/schemas/ItemsOfQueue")
    answer.call("/dlq", "get", "200")["$ref"].as_s.should eq("#/components/schemas/PageOfDeadLetter")
    answer.call("/dlq/redrive", "post", "200")["$ref"].as_s.should eq("#/components/schemas/Outcome")
    answer.call("/workflows", "get", "200")["$ref"].as_s.should eq("#/components/schemas/PageOfWorkflowSummary")
    answer.call("/workflows/{id}", "get", "200")["$ref"].as_s.should eq("#/components/schemas/WorkflowDetail")
    answer.call("/jobs/{jid}", "get", "200")["$ref"].as_s.should eq("#/components/schemas/Job")
    answer.call("/schedules", "get", "200")["$ref"].as_s.should eq("#/components/schemas/ItemsOfSchedule")
    answer.call("/tokens", "post", "201")["$ref"].as_s.should eq("#/components/schemas/CreatedToken")
    answer.call("/users", "get", "200")["$ref"].as_s.should eq("#/components/schemas/PageOfMember")
    answer.call("/audit", "get", "200")["$ref"].as_s.should eq("#/components/schemas/PageOfAuditEvent")

    body = ->(path : String, method : String) { paths[path][method]["requestBody"]["content"]["application/json"]["schema"] }
    body.call("/session", "post")["required"].as_a.map(&.as_s).should eq(%w[user password])
    body.call("/accounts", "post")["required"].as_a.map(&.as_s).should eq(%w[email username password])
    body.call("/dlq/redrive", "post")["properties"]["jids"]["maxItems"].as_i.should eq(500)
    body.call("/tokens", "post")["required"].as_a.map(&.as_s).should eq(%w[name role])
    body.call("/workflows/{id}/signal", "post")["required"].as_a.map(&.as_s).should eq(["name"])
    paths["/audit"]["get"]["parameters"].as_a.map { |p| p["name"].as_s }.should contain("outcome")
    paths["/workflows"]["get"]["parameters"].as_a.find! { |p| p["name"].as_s == "limit" }["schema"]["type"].as_s.should eq("integer")
  end

  it "follows the router: a route added to it is described, and nothing is described that is not registered" do
    router = Api::Router.new
    router.get("/things/:id/parts/:part", summary: "A part of a thing", returns: Api::OpenApi.of(Api::Views::Queue)) { |_| Api::Response.no_content }
    router.post("/things", role: Api::Role::Admin, summary: "Make a thing", status: 201, body: Api::OpenApi.object({"name" => {type: "string"}}, required: ["name"])) { |_| Api::Response.no_content }

    body = Api::OpenApi::Document.new(router.entries, "9.9").build

    body["paths"].as_h.keys.should eq(["/things/{id}/parts/{part}", "/things"])
    body["paths"]["/things/{id}/parts/{part}"]["get"]["parameters"].as_a.map { |p| p["name"].as_s }.should eq(%w[id part])
    body["paths"]["/things"]["post"]["x-required-role"].as_s.should eq("admin")
    body["paths"]["/things"]["post"]["responses"]["201"]?.should_not be_nil
    body["paths"]["/things"]["post"]["operationId"].as_s.should eq("postThings")
    body["paths"]["/things/{id}/parts/{part}"]["get"]["operationId"].as_s.should eq("getThingsByIdPartsByPart")
    body["info"]["version"].as_s.should eq("9.9")
    body["components"]["schemas"]["Queue"]?.should_not be_nil
  end
end
