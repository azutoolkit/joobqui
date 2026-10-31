require "./operations_spec"
require "joobq_pro"
require "../../src/joobqui/workflow_publisher"

if ENV["CONTROL_TLS_TEST"]? == "1"
  describe "Worker-published workflow observations" do
    it "pins the exact definition, whitelists data and detects stale observations without replay" do
      ctx = OpenSSL::SSL::Context::Client.new
      ctx.ca_certificates = ENV["CONTROL_TLS_CA_FILE"]
      connector = TLSJobSpec::CP::TLSRedisConnector.new(TLSJobSpec::FixturePolicy.new, ctx)
      port = ENV["CONTROL_TLS_TEST_PORT"]
      conn = connector.connect(TLSJobSpec::CP::RedisEndpoint.new("rediss://worker:fixture-pass@redis-test.example:#{port}/0"))
      begin
        definition = JoobQPro::Workflows::Definition.new("Projection", [JoobQPro::Workflows::Step.activity("start", "Mail"), JoobQPro::Workflows::Step.signal("approval", "ok", ["start"])])
        state = JoobQPro::Workflows::State.new
        state.workflow_id = "projection-run"; state.name = definition.name; state.def_hash = definition.hash_id; state.seq = 3_i64
        state.step("start").input = JSON.parse(%({"password":"never-export"}))
        completed = JoobQPro::Workflows::StepState.new
        completed.input = JSON.parse(%({"password":"never-export"}))
        completed.status = JoobQPro::Workflows::StepStatus::Completed
        state.steps["start"] = completed
        conn.command(["HSET", "joobq_pro:wf:meta:projection-run", "name", state.name, "def_hash", state.def_hash, "seq", "3", "status", "running"])
        JoobQUI::WorkflowPublisher.publish(conn, definition, state).should be_true
        adapter = TO::CP::RedisOperations.new(->(args : Array(String)) { conn.command(args) })
        row = adapter.read("workflow-graph", 0, "", "waiting", state.workflow_id)["items"][0]
        row["publication_status"].as_s.should eq("current")
        row["nodes"][0]["status"].as_s.should eq("completed")
        row["nodes"][0]["dependsOn"].as_a.should be_empty
        row["nodes"][1]["dependsOn"][0].as_s.should eq("start")
        row.to_json.should_not contain("never-export")
        raw = JSON.parse(conn.command(["GET", "joobqui:workflow:run:v1:projection-run"]).not_nil!)
        raw["nodes"][0].as_h["dependsOn"] = JSON.parse(%(["approval"]))
        conn.command(["SET", "joobqui:workflow:run:v1:projection-run", raw.to_json])
        expect_raises(Exception) { adapter.read("workflow-graph", 0, "", "waiting", state.workflow_id) }
        JoobQUI::WorkflowPublisher.publish(conn, definition, state).should be_true
        conn.command(["HSET", "joobq_pro:wf:meta:projection-run", "seq", "4"])
        JoobQUI::WorkflowPublisher.publish(conn, definition, state).should be_false
        adapter.read("workflow-graph", 0, "", "waiting", state.workflow_id)["items"][0]["publication_status"].as_s.should eq("stale")
        conn.command(["HSET", "joobq_pro:wf:meta:projection-run", "def_hash", "other"])
        expect_raises(Exception) { adapter.read("workflow-graph", 0, "", "waiting", state.workflow_id) }
        conn.command(["DEL", "joobqui:workflow:run:v1:projection-run"])
        adapter.read("workflow-graph", 0, "", "waiting", state.workflow_id)["items"][0]["publication_status"].as_s.should eq("unpublished")
      ensure
        conn.command(["DEL", "joobqui:workflow:run:v1:projection-run", "joobq_pro:wf:meta:projection-run"])
        conn.close
      end
    end
  end
end
