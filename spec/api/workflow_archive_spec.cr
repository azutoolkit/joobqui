require "file_utils"
require "./workflow_support"

private ADMIN = WfSpec::ADMIN

# Runs the block with a workflow archive in a directory of its own, installed in the access server, and removes the directory.
private def with_archive(redacted : Bool = true, max_runs : Int32 = 100, max_bytes : Int64 = 16_i64 * 1024 * 1024, & : JoobQUI::Api::WorkflowArchive ->) : Nil
  dir = File.tempname("joobqui-archive")
  Dir.mkdir_p(dir, 0o700)
  archive = JoobQUI::Api::WorkflowArchive.new(dir, redacted, max_runs, max_bytes)
  AccessSpec.use_archive(archive)
  begin
    yield archive
  ensure
    FileUtils.rm_rf(dir)
  end
end

# What the retention task of the access server does: the server's own client carries the archive.
private def retention(audit : JoobQUI::Api::AuditLog = JoobQUI::Api::MemoryAuditLog.new, days : Int32 = 30) : JoobQUI::Api::Retention
  client = AccessSpec.api.client
  settings = JoobQUI::Api::Retention::Settings.new(nil, 500, 1.hour, days.days)
  JoobQUI::Api::Retention.new(ApiSpec.store.redis, audit, settings, prune: ->(before : Time, limit : Int32) { client.prune(before, limit) }, archive: true,
    archive_failures: -> { client.archive_failures }, exists: ->(id : String) { WfSpec.engine.exists?(id) }, archive_dir: AccessSpec.api.client.archive.try { |a| a.as(JoobQPro::Workflows::FileArchive).dir })
end

# Starts a run, ends it, and has retention archive and delete it.
private def archived(id : String, input = nil, reason : String? = nil) : Nil
  WfSpec.start(id: id, input: input)
  WfSpec.post("/api/v1/workflows/#{id}/terminate", reason ? {reason: reason} : nil).status.should eq(204)
  retention.run_workflows_once(Time.utc + 40.days).should eq(1)
end

private def metrics_body : String
  request = HTTP::Request.new("GET", "/metrics")
  ApiSpec::HEADER.each { |k, v| request.headers[k] = v }
  io = IO::Memory.new
  response = HTTP::Server::Response.new(io)
  AccessSpec.api.metrics.call(HTTP::Server::Context.new(request, response))
  response.close
  HTTP::Client::Response.from_io(IO::Memory.new(io.to_s)).body
end

private def route_call(resource : JoobQUI::Api::Resources::WorkflowArchiveRoutes, method : String, path : String) : Int32
  router = ApiSpec::SpecRouter.new
  resource.routes(router.azu)
  action, params, _, _ = router.route(method, path.split('?').first)
  context = HTTP::Server::Context.new(HTTP::Request.new(method, path), HTTP::Server::Response.new(IO::Memory.new))
  request = JoobQUI::Api::Request.new(context, params)
  request.principal = JoobQUI::Api::Principal.new("spec", cookie: false, role: JoobQUI::Api::Role::Admin)
  action.call(request).status
end

describe "workflow archive" do
  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    AccessSpec.reset
    WfSpec.register(WfSpec.ledger)
  end

  describe "settings" do
    env = ->(values : Hash(String, String)) { ->(name : String) { values[name]? } }

    it "is off without a directory" do
      JoobQUI::Api::WorkflowArchive.from_env(env.call({} of String => String)).should be_nil
      JoobQUI::Api::WorkflowArchive.from_env(env.call({"JOOBQUI_WORKFLOW_ARCHIVE_DIR" => "  "})).should be_nil
    end

    it "creates the directory private, redacts by default and reads the limits" do
      dir = File.tempname("joobqui-archive-env")
      begin
        archive = JoobQUI::Api::WorkflowArchive.from_env(env.call({"JOOBQUI_WORKFLOW_ARCHIVE_DIR" => dir})).not_nil!

        {archive.redacted?, archive.max_runs, archive.max_bytes, archive.dir}.should eq({true, 50_000, 16_i64 * 1024 * 1024, File.expand_path(dir)})
        File.info(dir).permissions.value.should eq(0o700)
        configured = JoobQUI::Api::WorkflowArchive.from_env(env.call({"JOOBQUI_WORKFLOW_ARCHIVE_DIR" => dir, "JOOBQUI_WORKFLOW_ARCHIVE_REDACT" => "false",
                                                                      "JOOBQUI_WORKFLOW_ARCHIVE_MAX_RUNS" => "10", "JOOBQUI_WORKFLOW_ARCHIVE_MAX_BYTES" => "1048576"})).not_nil!
        {configured.redacted?, configured.max_runs, configured.max_bytes}.should eq({false, 10, 1_048_576_i64})
      ensure
        FileUtils.rm_rf(dir)
      end
    end

    it "keeps redacting for anything but an explicit false, and falls back to the defaults for numbers out of range" do
      %w[false FALSE 0 no off].each { |value| JoobQUI::Api::WorkflowArchive.redact?(value).should be_false }
      [nil, "", "true", "1", "yes", "on", "maybe", "fals"].each { |value| JoobQUI::Api::WorkflowArchive.redact?(value).should be_true }
      dir = File.tempname("joobqui-archive-env")
      begin
        archive = JoobQUI::Api::WorkflowArchive.from_env(env.call({"JOOBQUI_WORKFLOW_ARCHIVE_DIR" => dir, "JOOBQUI_WORKFLOW_ARCHIVE_MAX_RUNS" => "0",
                                                                   "JOOBQUI_WORKFLOW_ARCHIVE_MAX_BYTES" => "ten"})).not_nil!
        {archive.max_runs, archive.max_bytes}.should eq({50_000, 16_i64 * 1024 * 1024})
      ensure
        FileUtils.rm_rf(dir)
      end
    end

    it "makes a new directory private and only reports one that exists with looser permissions" do
      dir = File.tempname("joobqui-archive-env")
      Dir.mkdir_p(dir, 0o755)
      begin
        JoobQUI::Api::WorkflowArchive.from_env(env.call({"JOOBQUI_WORKFLOW_ARCHIVE_DIR" => dir})).should_not be_nil
        File.info(dir).permissions.value.should eq(0o755) # not ours to change
      ensure
        FileUtils.rm_rf(dir)
      end
    end

    it "caps the sizes it will hold in memory" do
      dir = File.tempname("joobqui-archive-env")
      begin
        archive = JoobQUI::Api::WorkflowArchive.from_env(env.call({"JOOBQUI_WORKFLOW_ARCHIVE_DIR" => dir, "JOOBQUI_WORKFLOW_ARCHIVE_MAX_RUNS" => "200001",
                                                                   "JOOBQUI_WORKFLOW_ARCHIVE_MAX_BYTES" => "67108865"})).not_nil!
        {archive.max_runs, archive.max_bytes}.should eq({50_000, 16_i64 * 1024 * 1024}) # out of range: the defaults
        capped = JoobQUI::Api::WorkflowArchive.from_env(env.call({"JOOBQUI_WORKFLOW_ARCHIVE_DIR" => dir, "JOOBQUI_WORKFLOW_ARCHIVE_MAX_RUNS" => "200000",
                                                                  "JOOBQUI_WORKFLOW_ARCHIVE_MAX_BYTES" => "67108864"})).not_nil!
        {capped.max_runs, capped.max_bytes}.should eq({200_000, 64_i64 * 1024 * 1024})
      ensure
        FileUtils.rm_rf(dir)
      end
    end

    it "stops the start when the directory cannot be used, so retention never runs unarchived by mistake" do
      expect_raises(JoobQUI::Api::WorkflowArchive::ConfigError, /JOOBQUI_WORKFLOW_ARCHIVE_DIR/) do
        JoobQUI::Api::WorkflowArchive.from_env(env.call({"JOOBQUI_WORKFLOW_ARCHIVE_DIR" => "/dev/null/archive"}))
      end
    end
  end

  describe "capabilities and the retention view" do
    it "reports the archive only where one is configured" do
      WfSpec.get("/api/v1/capabilities")["features"]["workflow_archive"].as_bool.should be_false
      WfSpec.get("/api/v1/workflow-retention")["archive"].raw.should be_nil
      %w[/workflow-archive /workflow-archive/x].each { |path| WfSpec.get("/api/v1#{path}").status.should eq(404) }
      WfSpec.post("/api/v1/workflow-archive/x/replay").status.should eq(404)
      metrics_body.should_not contain("joobqui_workflow_archived_total")

      with_archive do
        features = WfSpec.get("/api/v1/capabilities")["features"]
        {features["workflow_archive"].as_bool, features["workflow_build_ids"].as_bool, features["workflow_scopes"].as_bool}.should eq({true, true, true})
        view = WfSpec.get("/api/v1/workflow-retention")["archive"]
        {view["enabled"].as_bool, view["redacted"].as_bool, view["max_runs"].as_i, view["runs"].as_i, view["archived_total"].as_i, view["failures"].as_i, view["recent_failures"].as_a.size}
          .should eq({true, true, 100, 0, 0, 0, 0})
        metrics_body.should contain("joobqui_workflow_archived_total 0")
      end
    end
  end

  describe "archiving by retention" do
    it "writes a run to the archive before deleting it, redacted, and says so everywhere" do
      with_archive do |archive|
        WfSpec.start(id: "arch-1", input: {password: "hunter2", note: "keep me"})
        WfSpec.post("/api/v1/workflows/arch-1/terminate", {reason: "api_key=sk-test-999 was leaked"})
        before = WfSpec.get("/api/v1/workflows/arch-1/history")["items"].as_a
        audit = JoobQUI::Api::MemoryAuditLog.new

        retention(audit).run_workflows_once(Time.utc + 40.days).should eq(1)

        WfSpec.get("/api/v1/workflows/arch-1").status.should eq(404)
        stored = archive.archive.read("arch-1").not_nil!
        {stored.redacted, stored.events.size}.should eq({true, before.size})
        stored.to_json.should_not contain("hunter2")
        stored.to_json.should_not contain("sk-test-999")
        stored.to_json.should contain("keep me") # the masking is the console's, not the removal of every value
        audit.events.map { |event| {event.action, event.detail} }.should eq([{"workflow.retention", "1 removed, archived"}])

        view = WfSpec.get("/api/v1/workflow-retention")
        {view["archive"]["archived_total"].as_i, view["archive"]["runs"].as_i, view["archive"]["failures"].as_i, view["total_removed"].as_i}.should eq({1, 1, 0, 1})
        metrics_body.should contain("joobqui_workflow_archived_total 1")
        metrics_body.should contain("joobqui_workflow_archive_failures 0")
      end
    end

    it "leaves a run in Redis when it cannot be archived, and reports it with the secrets masked" do
      with_archive(max_bytes: 4000_i64) do |held|
        WfSpec.start(id: "big-run", input: {blob: "x" * 20_000})
        WfSpec.post("/api/v1/workflows/big-run/terminate")
        audit = JoobQUI::Api::MemoryAuditLog.new

        retention(audit).run_workflows_once(Time.utc + 40.days).should eq(0)

        WfSpec.get("/api/v1/workflows/big-run").status.should eq(200)
        archive = WfSpec.get("/api/v1/workflow-retention")["archive"]
        {archive["failures"].as_i, archive["archived_total"].as_i, archive["runs"].as_i}.should eq({1, 0, 0})
        failure = archive["recent_failures"].as_a.first
        {failure["id"].as_s, failure["message"].as_s.includes?("big-run"), failure["at"].as_i64 > 0}.should eq({"big-run", true, true})
        {archive["configured_here"].as_bool, archive["configured_cluster"].as_bool}.should eq({true, true})
        metrics_body.should contain("joobqui_workflow_archive_failures 1")
        audit.events.map { |event| {event.action, event.detail, event.outcome} }.should eq([{"workflow.retention", "1 runs left in Redis because they could not be archived", "failure"}])
        failure["message"].as_s.should_not contain(held.dir)

        # Once the run is gone (deleted by hand) it is no longer unarchived.
        AccessSpec.api.client.retire("big-run", archive: false).should be_true
        retention.run_workflows_once(Time.utc + 40.days)
        WfSpec.get("/api/v1/workflow-retention")["archive"]["failures"].as_i.should eq(0)
        WfSpec.get("/api/v1/workflow-retention")["archive"]["recent_failures"].as_a.should be_empty
        metrics_body.should contain("joobqui_workflow_archive_failures 0")
      end
    end
  end

  describe "an instance without the archive" do
    it "skips the workflow pass, with an error row and a metric, once another instance has archived" do
      with_archive do
        archived("first")
        WfSpec.start(id: "keep-me")
        WfSpec.post("/api/v1/workflows/keep-me/terminate")
      end
      AccessSpec.use_archive(nil)
      audit = JoobQUI::Api::MemoryAuditLog.new
      client = AccessSpec.api.client
      settings = JoobQUI::Api::Retention::Settings.new(nil, 500, 1.hour, 30.days)
      bare = JoobQUI::Api::Retention.new(ApiSpec.store.redis, audit, settings, prune: ->(before : Time, limit : Int32) { client.prune(before, limit) })

      bare.run_workflows_once(Time.utc + 40.days).should eq(0)

      WfSpec.get("/api/v1/workflows/keep-me").status.should eq(200)
      audit.events.map { |event| {event.action, event.outcome} }.should eq([{"workflow.retention", "failure"}])
      view = WfSpec.get("/api/v1/workflow-retention")["archive"]
      {view["configured_here"].as_bool, view["configured_cluster"].as_bool, view["redacted"].raw, view["max_runs"].raw, view["runs"].raw, view["archived_total"].as_i, view["skipped_passes"].as_i}
        .should eq({false, true, nil, nil, nil, 1, 1})
      metrics_body.should contain("joobqui_workflow_retention_skipped_total 1")

      ApiSpec.store.redis.del(JoobQUI::Api::Retention::ARCHIVE_KEY) # archiving switched off on purpose
      bare.run_workflows_once(Time.utc + 40.days).should eq(1)
      WfSpec.get("/api/v1/workflow-retention")["archive"].raw.should be_nil
    end

    it "does nothing special while no instance has ever archived" do
      WfSpec.start(id: "plain-old")
      WfSpec.post("/api/v1/workflows/plain-old/terminate")
      client = AccessSpec.api.client
      settings = JoobQUI::Api::Retention::Settings.new(nil, 500, 1.hour, 30.days)
      bare = JoobQUI::Api::Retention.new(ApiSpec.store.redis, JoobQUI::Api::MemoryAuditLog.new, settings, prune: ->(before : Time, limit : Int32) { client.prune(before, limit) })

      bare.run_workflows_once(Time.utc + 40.days).should eq(1)
    end
  end

  describe "reading" do
    it "lists archived runs newest first in pages, and finds none in an empty archive" do
      with_archive do
        WfSpec.get("/api/v1/workflow-archive")["items"].as_a.should be_empty
        3.times { |index| archived("page-#{index}") }

        first = WfSpec.get("/api/v1/workflow-archive?limit=2")
        second = WfSpec.get("/api/v1/workflow-archive?limit=2&cursor=#{first["next_cursor"].as_s}")

        first["items"].as_a.size.should eq(2)
        second["items"].as_a.size.should eq(1)
        second["next_cursor"].raw.should be_nil
        (first["items"].as_a + second["items"].as_a).map { |item| item["id"].as_s }.sort!.should eq(["page-0", "page-1", "page-2"])
        item = first["items"].as_a.first
        {item["archived_at"].as_i64 > 0, item["bytes"].as_i64 > 0}.should eq({true, true})
        WfSpec.get("/api/v1/workflow-archive?cursor=junk").status.should eq(422)
      end
    end

    it "marks an entry whose header cannot be read, which cannot be opened" do
      with_archive do |archive|
        archived("real")
        file = Dir.glob(File.join(archive.dir, "**", "*.json.gz")).first
        File.copy(file, File.join(File.dirname(file), "#{"0" * 64}.json.gz"))

        items = WfSpec.get("/api/v1/workflow-archive")["items"].as_a

        items.size.should eq(2)
        items.map { |item| {item["id"].as_s.starts_with?('?'), item["unreadable"].as_bool} }.sort_by!(&.to_s).should eq([{false, false}, {true, true}])
      end
    end

    it "shows an archived run like a live one: its final state without payloads, and its events masked" do
      with_archive do
        archived("shown", {password: "hunter2", note: "keep me"}, "token=abc123 expired")

        reply = WfSpec.get("/api/v1/workflow-archive/shown")

        reply.status.should eq(200)
        {reply["id"].as_s, reply["redacted"].as_bool, reply["summary"]["name"].as_s, reply["summary"]["status"].as_s, reply["events_total"].as_i}.should eq({"shown", true, "ledger", "terminated", reply["events"].as_a.size})
        reply["next_after_seq"].raw.should be_nil
        detail = reply["detail"]
        {detail["id"].as_s, detail["status"].as_s, detail["input"].raw, detail["steps"].as_a.map { |step| step["id"].as_s }}.should eq({"shown", "terminated", nil, ["approval"]})
        started = reply["events"].as_a.first
        {started["type"].as_s, started["data"]["input"]["password"].as_s, started["data"]["input"]["note"].as_s}.should eq({"workflow_started", "[redacted]", "keep me"})
        reply.body.should_not contain("hunter2")
        reply.body.should_not contain("abc123")
        WfSpec.get("/api/v1/workflow-archive/ghost").status.should eq(404)
      end
    end

    it "masks what the API returns even when the archive kept the payloads" do
      with_archive(redacted: false) do |archive|
        archived("plain", {password: "hunter2", note: "keep me"})

        archive.archive.read("plain").not_nil!.to_json.should contain("hunter2")
        reply = WfSpec.get("/api/v1/workflow-archive/plain")

        started = reply["events"].as_a.first["data"]["input"]
        {reply["redacted"].as_bool, started["note"].as_s, started["password"].as_s, reply["detail"]["input"].raw}.should eq({false, "keep me", "[redacted]", nil})
        reply.body.should_not contain("hunter2")
      end
    end

    it "pages the events by position and says where to continue" do
      with_archive do
        WfSpec.start(id: "paged")
        4.times { |index| WfSpec.post("/api/v1/workflows/paged/signal", {name: "noise-#{index}"}) }
        WfSpec.post("/api/v1/workflows/paged/terminate")
        live = WfSpec.get("/api/v1/workflows/paged/history")["items"].as_a.map { |event| event["seq"].as_i64 }
        retention.run_workflows_once(Time.utc + 40.days).should eq(1)

        seen = [] of Int64
        after = 0_i64
        loop do
          page = WfSpec.get("/api/v1/workflow-archive/paged?limit=2&after_seq=#{after}")
          seen.concat page["events"].as_a.map { |event| event["seq"].as_i64 }
          after = page["next_after_seq"].as_i64? || break
        end

        seen.should eq(live)
        WfSpec.get("/api/v1/workflow-archive/paged?after_seq=-1").status.should eq(422)
        WfSpec.get("/api/v1/workflow-archive/paged?after_seq=zero").status.should eq(422)
        WfSpec.get("/api/v1/workflow-archive/paged?after_seq=#{live.last}")["events"].as_a.should be_empty
      end
    end

    it "cuts a page of large events by size, and announces an event too big to show by its size" do
      with_archive(redacted: false) do
        WfSpec.start(id: "heavy")
        25.times { |index| WfSpec.post("/api/v1/workflows/heavy/signal", {name: "blob-#{index}", payload: {data: "x" * 100_000}}).status.should eq(204) }
        WfSpec.post("/api/v1/workflows/heavy/terminate")
        WfSpec.start(id: "huge", input: {data: "y" * 150_000})
        WfSpec.post("/api/v1/workflows/huge/terminate")
        retention.run_workflows_once(Time.utc + 40.days).should eq(2)

        page = WfSpec.get("/api/v1/workflow-archive/heavy")
        huge = WfSpec.get("/api/v1/workflow-archive/huge")

        page["events"].as_a.size.should be < 25
        page["next_after_seq"].as_i64?.should_not be_nil
        page.body.bytesize.should be < 2_500_000
        page["events_total"].as_i.should be > page["events"].as_a.size
        started = huge["events"].as_a.first
        started["data"]["$truncated"].as_i.should be > 150_000
        huge.body.should_not contain("yyyyyyyyyy")
        huge.body.bytesize.should be < 20_000 # the final state does not carry the payload either
      end
    end

    it "finds a run whose id has slashes, and answers 503 for a file that cannot be read" do
      with_archive do |archive|
        WfSpec.start(id: "slashed")
        WfSpec.post("/api/v1/workflows/slashed/terminate")
        client = AccessSpec.api.client
        archive.archive.write("parent/step/1", client.describe("slashed"), client.history("slashed"))

        WfSpec.get("/api/v1/workflow-archive/parent%2Fstep%2F1").status.should eq(200)
        Dir.glob(File.join(archive.dir, "**", "*.json.gz")).each { |file| File.write(file, "not gzip") }

        broken = WfSpec.get("/api/v1/workflow-archive/parent%2Fstep%2F1")

        {broken.status, broken["error"]["code"].as_s, broken["error"]["message"].as_s}.should eq({503, "unavailable", "This archived run cannot be read"})
        broken.body.should_not contain("not gzip")
      end
    end
  end

  describe "replay" do
    it "replays an archived run against the definition registered now when the archive kept the payloads, and audits it" do
      with_archive(redacted: false) do
        archived("again", {note: "x"})

        reply = WfSpec.post("/api/v1/workflow-archive/again/replay")

        reply.status.should eq(200)
        {reply["ok"].as_bool, reply["events"].as_i > 0, reply["divergence"].raw}.should eq({true, true, nil})
        WfSpec.audit.select { |row| row.first == "workflow_archive.replay" }.should eq([{"workflow_archive.replay", "again", nil, "success"}])
      end
    end

    it "refuses a redacted copy (409 archive_redacted), an unknown run and a workflow that is not registered (404)" do
      with_archive do
        archived("redacted")

        denied = WfSpec.post("/api/v1/workflow-archive/redacted/replay")

        {denied.status, denied["error"]["code"].as_s}.should eq({409, "archive_redacted"})
        WfSpec.post("/api/v1/workflow-archive/ghost/replay").status.should eq(404)
      end
      with_archive(redacted: false) do |archive|
        WfSpec.start(id: "orphan")
        WfSpec.post("/api/v1/workflows/orphan/terminate")
        client = AccessSpec.api.client
        state = client.describe("orphan")
        state.name = "nobody"
        archive.archive.write("orphan-copy", state, client.history("orphan"))

        WfSpec.post("/api/v1/workflow-archive/orphan-copy/replay").status.should eq(404)
      end
    end

    it "refuses a history over the replay limits, with the same code as a live run" do
      with_archive(redacted: false) do |archive|
        WfSpec.start(id: "long")
        3.times { |index| WfSpec.post("/api/v1/workflows/long/signal", {name: "s-#{index}"}) }
        WfSpec.post("/api/v1/workflows/long/terminate")
        client = AccessSpec.api.client
        archive.archive.write("long", client.describe("long"), client.history("long"))
        store = WfSpec.engine
        presenter = JoobQUI::Api::Resources::WorkflowPresenter.new(WfSpec::Engine::DefinitionCache.new(store))
        small = JoobQUI::Api::Resources::WorkflowArchiveRoutes.new(archive.archive, store, presenter, 2)
        tiny = JoobQUI::Api::Resources::WorkflowArchiveRoutes.new(archive.archive, store, presenter, 100, 10_i64)

        [small, tiny].each do |resource|
          error = expect_raises(JoobQUI::Api::Error) { route_call(resource, "POST", "/workflow-archive/long/replay") }
          {error.http_status, error.code}.should eq({422, "history_too_large"})
        end
      end
    end
  end

  describe "bounds and roles" do
    it "lets viewers read and only operators replay" do
      with_archive(redacted: false) do
        archived("roles")
        viewer = WfSpec.signed_in(JoobQUI::Api::Role::Viewer)

        WfSpec.get("/api/v1/workflow-archive", viewer).status.should eq(200)
        WfSpec.get("/api/v1/workflow-archive/roles", viewer).status.should eq(200)
        WfSpec.post("/api/v1/workflow-archive/roles/replay", nil, viewer).status.should eq(403)
        WfSpec.post("/api/v1/workflow-archive/roles/replay").status.should eq(200)
      end
    end

    it "lets only so many archive reads and replays run at once, and limits how often a client reads" do
      with_archive(redacted: false) do |archive|
        archived("limits")
        store = WfSpec.engine
        presenter = JoobQUI::Api::Resources::WorkflowPresenter.new(WfSpec::Engine::DefinitionCache.new(store))
        busy = JoobQUI::Api::Resources::WorkflowArchiveRoutes.new(archive.archive, store, presenter, heavy: JoobQUI::Api::Resources::Gate.new(0))
        limited = JoobQUI::Api::Resources::WorkflowArchiveRoutes.new(archive.archive, store, presenter, lookups: JoobQUI::Api::LoginThrottle.new(limit: 2, window: 1.minute))

        [{"GET", "/workflow-archive"}, {"GET", "/workflow-archive/limits"}, {"POST", "/workflow-archive/limits/replay"}].each do |(method, path)|
          error = expect_raises(JoobQUI::Api::TooManyRequests) { route_call(busy, method, path) }
          error.retry_after.should be > 0
        end
        route_call(limited, "GET", "/workflow-archive").should eq(200)
        route_call(limited, "GET", "/workflow-archive/limits").should eq(200)
        expect_raises(JoobQUI::Api::TooManyRequests) { route_call(limited, "GET", "/workflow-archive") }
      end
    end

    it "gives the place back after a read that fails" do
      with_archive do |archive|
        store = WfSpec.engine
        resource = JoobQUI::Api::Resources::WorkflowArchiveRoutes.new(archive.archive, store, JoobQUI::Api::Resources::WorkflowPresenter.new(WfSpec::Engine::DefinitionCache.new(store)),
          heavy: JoobQUI::Api::Resources::Gate.new(1))

        3.times { expect_raises(JoobQUI::Api::NotFound) { route_call(resource, "GET", "/workflow-archive/ghost") } }

        route_call(resource, "GET", "/workflow-archive").should eq(200)
      end
    end
  end
end
