require "./workflow_support"

private def ids_of(reply : ApiSpec::Reply) : Array(String)
  reply["items"].as_a.map { |item| item["id"].as_s }
end

describe "workflow search attributes" do
  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    AccessSpec.reset
    WfSpec.register(WfSpec.ledger)
  end

  describe "the schema" do
    it "lists the registered names with their types, the engine's own, and which names are masked" do
      WfSpec.attributes

      reply = WfSpec.get("/api/v1/workflow-attributes")

      reply.status.should eq(200)
      by_name = reply["items"].as_a.to_h { |item| {item["name"].as_s, item} }
      by_name["customer"]["type"].as_s.should eq("keyword")
      by_name["total"]["type"].as_s.should eq("int")
      by_name["due"]["type"].as_s.should eq("time")
      by_name["customer"]["system"].as_bool.should be_false
      by_name["schedule_id"]["system"].as_bool.should be_true
      by_name["api_token"]["masked"].as_bool.should be_true
      by_name["customer"]["masked"].as_bool.should be_false
      reply["items"].as_a.map { |item| item["name"].as_s }.should eq(by_name.keys.sort)
      reply["limits"]["max_per_workflow"].as_i.should eq(20)
      reply["limits"]["max_conditions"].as_i.should eq(8)
    end

    it "lets a viewer read it" do
      WfSpec.get("/api/v1/workflow-attributes", WfSpec.signed_in(JoobQUI::Api::Role::Viewer)).status.should eq(200)
    end
  end

  describe "registering a name" do
    it "is for admins: 201 the first time, 200 for the same name and type, 409 for another type" do
      first = WfSpec.post("/api/v1/workflow-attributes", {name: "region", type: "keyword"}, WfSpec::ADMIN)
      again = WfSpec.post("/api/v1/workflow-attributes", {name: "region", type: "Keyword"}, WfSpec::ADMIN)
      other = WfSpec.post("/api/v1/workflow-attributes", {name: "region", type: "int"}, WfSpec::ADMIN)

      {first.status, again.status, other.status}.should eq({201, 200, 409})
      first.json.as_h.should eq({"name" => JSON::Any.new("region"), "type" => JSON::Any.new("keyword"), "system" => JSON::Any.new(false), "masked" => JSON::Any.new(false)})
      other["error"]["code"].as_s.should eq("conflict")
      WfSpec.get("/api/v1/workflow-attributes")["items"].as_a.map { |item| item["name"].as_s }.should contain("region")
    end

    it "refuses a bad name, a reserved name, an unknown type, and anyone below admin" do
      WfSpec.post("/api/v1/workflow-attributes", {name: "Bad Name", type: "keyword"}, WfSpec::ADMIN).status.should eq(422)
      WfSpec.post("/api/v1/workflow-attributes", {name: "schedule_id", type: "keyword"}, WfSpec::ADMIN).status.should eq(422)
      WfSpec.post("/api/v1/workflow-attributes", {name: "region", type: "text"}, WfSpec::ADMIN).status.should eq(422)
      WfSpec.post("/api/v1/workflow-attributes", {name: "region"}, WfSpec::ADMIN).status.should eq(422)
      denied = WfSpec.post("/api/v1/workflow-attributes", {name: "region", type: "keyword"})
      denied.status.should eq(403)
      denied["error"]["code"].as_s.should eq("forbidden_role")
      WfSpec.get("/api/v1/workflow-attributes")["items"].as_a.map { |item| item["name"].as_s }.should_not contain("region")
    end

    it "is audited by name and type" do
      WfSpec.post("/api/v1/workflow-attributes", {name: "region", type: "keyword"}, WfSpec::ADMIN)

      WfSpec.audit.should eq([{"workflow.attribute_register", "region", "keyword", "success"}])
    end

    it "registers the declared names when the server starts, and the audit log shows the system did it, once" do
      audit = JoobQUI::Api::MemoryAuditLog.new
      authenticator = JoobQUI::Api::Authenticators.new([JoobQUI::Api::BearerTokens.new([JoobQUI::Api::BearerTokens.hash(ApiSpec::TOKEN)])] of JoobQUI::Api::Authenticator)
      server = JoobQUI::Api::Server.new(authenticator, {"joobqui" => "spec"}, ApiSpec.credentials, JoobQUI::Api::StaticQueues.new({"default" => 1}), ApiSpec.store,
        audit: audit, workflow_attributes: JoobQUI::Api::DeclaredAttributes.parse("region:keyword,size:int"))

      server.register_workflow_attributes
      server.register_workflow_attributes

      audit.events.map { |event| {event.actor, event.action, event.target, event.detail} }.should eq([
        {"system", "workflow.attribute_register", "region", "keyword (JOOBQUI_WORKFLOW_ATTRIBUTES)"},
        {"system", "workflow.attribute_register", "size", "int (JOOBQUI_WORKFLOW_ATTRIBUTES)"},
      ])
    end

    it "registers the names a deployment declares, and skips a typo without stopping the rest" do
      declared = JoobQUI::Api::DeclaredAttributes.parse("region:keyword, size : INT ,bad,x:unknown,Bad_Name:int,,ok_2:bool")

      declared.map { |item| {item.name, item.type.wire} }.should eq([{"region", "keyword"}, {"size", "int"}, {"ok_2", "bool"}])
      engine = WfSpec.engine
      WfSpec::Engine::Visibility.new(engine).register("region", WfSpec::Engine::AttributeType::Int)
      JoobQUI::Api::DeclaredAttributes.register(WfSpec::Engine::Visibility.new(engine), declared) # region clashes: logged, the others still go in

      schema = WfSpec::Engine::Visibility.new(engine).schema
      [schema["region"], schema["size"], schema["ok_2"]].map(&.wire).should eq(["int", "int", "bool"])
    end
  end

  describe "starting a run with attributes" do
    before_each { WfSpec.attributes }

    it "stores them typed and shows them on the summary and the detail" do
      run = WfSpec.start(id: "a-1", attributes: {customer: "acme", total: 120, vip: true, due: "2026-12-01T00:00:00Z", ratio: 0.5})

      run["attributes"].as_h.transform_values(&.raw).should eq({"customer" => "acme", "total" => 120_i64, "vip" => true,
                                                                "due" => Time.utc(2026, 12, 1).to_unix_ms, "ratio" => 0.5})
      WfSpec.get("/api/v1/workflows/a-1")["attributes"]["customer"].as_s.should eq("acme")
      run["run"].as_i.should eq(1)
      run["root_id"].as_s.should eq("a-1")
      run["continued_to"].raw.should be_nil
      run["schedule"].raw.should be_nil
    end

    it "refuses an unregistered name, a value of the wrong type, and attributes that are not an object" do
      WfSpec.post("/api/v1/workflows", {name: "ledger", search_attributes: {ghost: "x"}}).status.should eq(422)
      wrong = WfSpec.post("/api/v1/workflows", {name: "ledger", search_attributes: {total: "many"}})
      wrong.status.should eq(422)
      wrong["error"]["message"].as_s.should contain("total")
      WfSpec.post("/api/v1/workflows", {name: "ledger", search_attributes: ["a"]}).status.should eq(422)
      WfSpec.post("/api/v1/workflows", {name: "ledger", search_attributes: {schedule_id: "x"}}).status.should eq(422)
      WfSpec.get("/api/v1/workflows")["items"].as_a.should be_empty
    end
  end

  describe "searching" do
    before_each do
      WfSpec.attributes
      WfSpec.start(id: "a", attributes: {customer: "acme", total: 100})
      sleep 2.milliseconds # runs are ordered by their start time
      WfSpec.start(id: "b", attributes: {customer: "acme-eu", total: 250, vip: true})
      sleep 2.milliseconds
      WfSpec.start(id: "c", attributes: {customer: "zeta", total: 50, due: 1_800_000_000_000_i64})
    end

    it "finds runs by equality, newest first, and says how many matched" do
      reply = WfSpec.get("/api/v1/workflows?eq=customer:acme")

      reply.status.should eq(200)
      ids_of(reply).should eq(["a"])
      reply["matched"].as_i.should eq(1)
      reply["truncated"].as_bool.should be_false
      reply["next_cursor"].raw.should be_nil
      reply["items"].as_a.first["attributes"]["total"].as_i.should eq(100)
    end

    it "finds runs by prefix, by range (either end open) and by a flag" do
      ids_of(WfSpec.get("/api/v1/workflows?prefix=customer:acme")).should eq(["b", "a"])
      ids_of(WfSpec.get("/api/v1/workflows?range=total:100..200")).should eq(["a"])
      ids_of(WfSpec.get("/api/v1/workflows?range=total:100..")).should eq(["b", "a"])
      ids_of(WfSpec.get("/api/v1/workflows?range=total:..100")).should eq(["c", "a"])
      ids_of(WfSpec.get("/api/v1/workflows?eq=vip:true")).should eq(["b"])
      ids_of(WfSpec.get("/api/v1/workflows?range=due:2027-01-01T00:00:00Z..")).should eq(["c"])
      ids_of(WfSpec.get("/api/v1/workflows?eq=due:1800000000000")).should eq(["c"])
    end

    it "requires every condition, and narrows by status and workflow name" do
      ids_of(WfSpec.get("/api/v1/workflows?prefix=customer:acme&range=total:200..")).should eq(["b"])
      ids_of(WfSpec.get("/api/v1/workflows?eq=customer:acme&status=running&name=ledger")).should eq(["a"])
      ids_of(WfSpec.get("/api/v1/workflows?eq=customer:acme&workflow=ledger")).should eq(["a"])
      ids_of(WfSpec.get("/api/v1/workflows?eq=customer:acme&status=completed")).should be_empty
      ids_of(WfSpec.get("/api/v1/workflows?eq=customer:acme&name=other")).should be_empty
    end

    it "pages with the cursor" do
      first = WfSpec.get("/api/v1/workflows?range=total:0..&limit=2")
      ids_of(first).should eq(["c", "b"])
      first["matched"].as_i.should eq(3)
      cursor = first["next_cursor"].as_s

      second = WfSpec.get("/api/v1/workflows?range=total:0..&limit=2&cursor=#{cursor}")
      ids_of(second).should eq(["a"])
      second["next_cursor"].raw.should be_nil
    end

    it "never answers 500 for a time that no calendar holds, and finds runs by an epoch beyond the usual" do
      ["eq=due:99999999999999999999", "eq=due:9223372036854775807", "range=due:..9223372036854775807", "range=due:-9223372036854775808..",
       "eq=due:0000-00-00T00:00:00Z", "range=total:1e999..", "range=total:..99999999999999999999", "eq=ratio:nan"].each do |query|
        status = WfSpec.get("/api/v1/workflows?#{query}").status
        {query, status.in?({200, 422})}.should eq({query, true})
      end
      ids_of(WfSpec.get("/api/v1/workflows?range=due:1000000000000..")).should eq(["c"])
    end

    it "keeps the old list shape without attribute filters" do
      reply = WfSpec.get("/api/v1/workflows")

      reply.json.as_h.keys.sort.should eq(["items", "next_cursor"])
      reply["items"].as_a.first["attributes"].as_h.should_not be_empty
    end

    it "refuses what it cannot read: text search, unknown or masked names, bad values, wrong kinds, too many conditions" do
      {
        "search=a&eq=customer:acme", "eq=ghost:1", "eq=nocolon", "eq=Customer:x", "eq=total:many", "eq=vip:maybe", "eq=due:soon",
        "range=customer:a..b", "range=total:5", "range=total:..", "prefix=total:1", "prefix=customer:", "eq=api_token:abc",
        "prefix=api_token:abc", "range=api_token:a..b", "range=total:1..2&range=total:3..4&eq=customer:a&eq=customer:b&eq=customer:c&eq=customer:d&eq=customer:e&eq=customer:f&eq=customer:g",
      }.each do |query|
        reply = WfSpec.get("/api/v1/workflows?#{query}")
        {query, reply.status}.should eq({query, 422})
      end
    end
  end

  describe "changing the attributes of a run" do
    before_each { WfSpec.attributes }

    it "sets and removes in one call, as one event, and answers the attributes now" do
      WfSpec.start(id: "u-1", attributes: {customer: "acme", total: 100})

      reply = WfSpec.post("/api/v1/workflows/u-1/attributes", {set: {total: 120, vip: true}, remove: ["customer"]})

      reply.status.should eq(200)
      reply["id"].as_s.should eq("u-1")
      reply["attributes"].as_h.transform_values(&.raw).should eq({"total" => 120_i64, "vip" => true})
      ids_of(WfSpec.get("/api/v1/workflows?range=total:110..")).should eq(["u-1"])
      ids_of(WfSpec.get("/api/v1/workflows?eq=customer:acme")).should be_empty
      events = WfSpec.get("/api/v1/workflows/u-1/history")["items"].as_a
      events.last["type"].as_s.should eq("search_attributes_upserted")
      events.last["data"]["set"]["total"].as_i.should eq(120)
      events.last["data"]["remove"].as_a.map(&.as_s).should eq(["customer"])
    end

    it "refuses an unknown run, a finished run, a bad value, a system name, an empty call and a viewer" do
      WfSpec.start(id: "u-2", attributes: {total: 1})

      WfSpec.post("/api/v1/workflows/ghost/attributes", {set: {total: 1}}).status.should eq(404)
      WfSpec.post("/api/v1/workflows/u-2/attributes", {set: {total: "x"}}).status.should eq(422)
      WfSpec.post("/api/v1/workflows/u-2/attributes", {set: {ghost: "x"}}).status.should eq(422)
      WfSpec.post("/api/v1/workflows/u-2/attributes", {set: {scheduled_at: 1}}).status.should eq(422)
      WfSpec.post("/api/v1/workflows/u-2/attributes", {remove: ["schedule_id"]}).status.should eq(422)
      WfSpec.post("/api/v1/workflows/u-2/attributes", {set: ["a"]}).status.should eq(422)
      WfSpec.post("/api/v1/workflows/u-2/attributes", {} of String => String).status.should eq(422)
      WfSpec.post("/api/v1/workflows/u-2/attributes", {set: {total: 2}}, WfSpec.signed_in(JoobQUI::Api::Role::Viewer)).status.should eq(403)
      WfSpec.get("/api/v1/workflows/u-2")["attributes"]["total"].as_i.should eq(1)

      WfSpec.post("/api/v1/workflows/u-2/terminate", {reason: "done"}).status.should eq(204)
      closed = WfSpec.post("/api/v1/workflows/u-2/attributes", {set: {total: 2}})
      closed.status.should eq(409)
      closed["error"]["code"].as_s.should eq("conflict")
    end

    it "refuses a run that would carry more than twenty attributes" do
      names = (1..21).map { |i| "n#{i}" }
      names.each { |name| WfSpec::Engine::Visibility.new(WfSpec.engine).register(name, WfSpec::Engine::AttributeType::Int) }
      WfSpec.start(id: "u-3")

      WfSpec.post("/api/v1/workflows/u-3/attributes", {set: names.to_h { |name| {name, 1} }}).status.should eq(422)
      WfSpec.post("/api/v1/workflows/u-3/attributes", {set: names.first(20).to_h { |name| {name, 1} }}).status.should eq(200)
    end

    it "audits the names and never the values" do
      WfSpec.start(id: "u-4", attributes: {customer: "acme"})

      WfSpec.post("/api/v1/workflows/u-4/attributes", {set: {customer: "very-private-customer", total: 7}, remove: ["vip"]})

      rows = WfSpec.audit.select { |row| row.first == "workflow.attributes" }
      rows.should eq([{"workflow.attributes", "u-4", "set customer, total; removed vip", "success"}])
      rows.to_s.should_not contain("very-private-customer")
    end
  end

  describe "re-driving" do
    before_each { WfSpec.attributes }

    it "starts the new run with the attributes of the old one" do
      WfSpec.start(id: "d-1", attributes: {customer: "acme", total: 5})
      WfSpec.start(id: "d-2", attributes: {customer: "zeta"})
      WfSpec.post("/api/v1/workflows/d-1/terminate")
      WfSpec.post("/api/v1/workflows/d-2/terminate")

      single = WfSpec.post("/api/v1/workflows/d-1/redrive")
      bulk = WfSpec.post("/api/v1/workflows/bulk", {action: "redrive", ids: ["d-2"]})

      single.status.should eq(201)
      single["attributes"].as_h.transform_values(&.raw).should eq({"customer" => "acme", "total" => 5_i64})
      bulk["succeeded"].as_i.should eq(1)
      ids_of(WfSpec.get("/api/v1/workflows?eq=customer:zeta&status=running")).should eq(["d-2-redrive"])
    end
  end

  describe "values that may be sensitive" do
    before_each { WfSpec.attributes }

    it "masks a secret-looking name everywhere it is shown, and cannot be searched" do
      WfSpec.start(id: "s-1", attributes: {customer: "acme", api_token: "tok-live-123"})

      summary = WfSpec.get("/api/v1/workflows/s-1")
      listed = WfSpec.get("/api/v1/workflows")["items"].as_a.first
      history = WfSpec.get("/api/v1/workflows/s-1/history").body
      WfSpec.post("/api/v1/workflows/s-1/attributes", {set: {api_token: "tok-live-456"}}).body.should_not contain("tok-live")

      summary["attributes"]["api_token"].as_s.should eq("[redacted]")
      listed["attributes"]["api_token"].as_s.should eq("[redacted]")
      summary["attributes"]["customer"].as_s.should eq("acme")
      history.should_not contain("tok-live")
      WfSpec.get("/api/v1/workflows?eq=api_token:tok-live-123").status.should eq(422)
      WfSpec.get("/api/v1/workflows/s-1/history").body.should_not contain("tok-live-456")
    end
  end
end
