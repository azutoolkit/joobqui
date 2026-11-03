require "spec"
require "file_utils"
require "../../src/workflows/frontend_e2e"

private def dummy_context(step_id = "smoke", attempt = 1) : JoobQPro::Workflows::ActivityContext
  store = JoobQPro::Workflows::Store.new(Redis::PooledClient.new)
  JoobQPro::Workflows::ActivityContext.new("wf-e2e-1", step_id, attempt, nil, store: store)
end

private def with_temp_frontend(& : String ->)
  dir = File.join(Dir.tempdir, "joobqui-e2e-spec-#{Random::Secure.hex(6)}")
  FileUtils.mkdir_p(File.join(dir, "e2e"))
  FileUtils.mkdir_p(File.join(dir, ".output/server"))
  JoobQUI::Workflows::FrontendE2E::SPECS.each_value do |spec_path, _|
    File.write(File.join(dir, spec_path), "// spec stub\n")
  end
  File.write(File.join(dir, ".output/server/index.mjs"), "// server stub\n")
  begin
    yield dir
  ensure
    FileUtils.rm_rf(dir)
  end
end

describe "JoobQUI::Workflows.frontend_e2e" do
  describe "blueprint definition" do
    it "defines build_console -> 6 parallel spec steps -> summarize with a progress query" do
      blueprint = JoobQUI::Workflows.frontend_e2e
      definition = blueprint.definition

      definition.name.should eq("frontend-e2e")
      definition.queries["progress"]?.should eq("${steps}")

      step_ids = definition.steps.map(&.id)
      step_ids.should eq([
        "build_console",
        "smoke",
        "flows",
        "workflow_ui",
        "workflow_features",
        "workflow_ops",
        "live_contract",
        "summarize",
      ])

      spec_steps = ["smoke", "flows", "workflow_ui", "workflow_features", "workflow_ops", "live_contract"]
      spec_steps.each do |id|
        step = definition.step(id)
        step.depends_on.should eq(["build_console"])
        step.retry.max_attempts.should eq(2)
      end

      summarize = definition.step("summarize")
      summarize.depends_on.should eq(spec_steps)
    end

    it "schedules all 6 spec steps in parallel after build_console and completes after summarize" do
      definition = JoobQUI::Workflows.frontend_e2e.definition
      state = JoobQPro::Workflows::State.new
      events = [] of JoobQPro::Workflows::HistoryEvent
      append = ->(event : JoobQPro::Workflows::HistoryEvent) do
        stamped = event.with_seq(events.size.to_i64 + 1)
        state.apply(stamped)
        events << stamped
      end

      now = Time.utc.to_unix_ms
      append.call(JoobQPro::Workflows::HistoryEvent.build(JoobQPro::Workflows::EventType::WorkflowStarted,
        ts: now, workflow_id: "e2e-run-1", name: definition.name, def_hash: definition.hash_id,
        input: JSON.parse({skip_build: true}.to_json), parent_id: nil))

      first_decision = JoobQPro::Workflows::Decider.decide(definition, state, now + 1)
      first_decision.events.map(&.step_id).should eq(["build_console"])
      first_decision.events.each { |event| append.call(event) }

      append.call(JoobQPro::Workflows::HistoryEvent.build(JoobQPro::Workflows::EventType::StepStarted,
        step_id: "build_console", attempt: 1, ts: now + 2, worker_id: "w-1"))
      build_out = JSON.parse(JoobQUI::Workflows::BuildConsoleResult.new(false, ".output/server/index.mjs", 0_i64).to_json)
      append.call(JoobQPro::Workflows::HistoryEvent.build(JoobQPro::Workflows::EventType::StepCompleted,
        step_id: "build_console", attempt: 1, ts: now + 3, output: build_out))

      parallel_decision = JoobQPro::Workflows::Decider.decide(definition, state, now + 4)
      scheduled_specs = parallel_decision.events.map(&.step_id)
      scheduled_specs.should eq(["smoke", "flows", "workflow_ui", "workflow_features", "workflow_ops", "live_contract"])
      parallel_decision.events.each { |event| append.call(event) }

      JoobQUI::Workflows::FrontendE2E::SPECS.each do |step_id, (spec_path, mode)|
        append.call(JoobQPro::Workflows::HistoryEvent.build(JoobQPro::Workflows::EventType::StepStarted,
          step_id: step_id, attempt: 1, ts: now + 5, worker_id: "w-1"))
        spec_out = JSON.parse(JoobQUI::Workflows::RunE2ESpecResult.new(spec_path, mode, 5, 0, 0, 0, 120_i64, 1).to_json)
        append.call(JoobQPro::Workflows::HistoryEvent.build(JoobQPro::Workflows::EventType::StepCompleted,
          step_id: step_id, attempt: 1, ts: now + 6, output: spec_out))
      end

      summary_decision = JoobQPro::Workflows::Decider.decide(definition, state, now + 7)
      summary_decision.events.map(&.step_id).should eq(["summarize"])
      summary_decision.events.each { |event| append.call(event) }

      append.call(JoobQPro::Workflows::HistoryEvent.build(JoobQPro::Workflows::EventType::StepStarted,
        step_id: "summarize", attempt: 1, ts: now + 8, worker_id: "w-1"))
      summary_out = JSON.parse(JoobQUI::Workflows::SummarizeE2EResult.new("passed", 6, 30, 0, 0, 0, 0_i64, 720_i64).to_json)
      append.call(JoobQPro::Workflows::HistoryEvent.build(JoobQPro::Workflows::EventType::StepCompleted,
        step_id: "summarize", attempt: 1, ts: now + 9, output: summary_out))

      final_decision = JoobQPro::Workflows::Decider.decide(definition, state, now + 10)
      final_decision.events.each { |event| append.call(event) }
      state.status.completed?.should be_true
    end
  end

  describe JoobQUI::Workflows::BuildConsole do
    it "skips building when skip_build is true and .output/server/index.mjs exists" do
      with_temp_frontend do |dir|
        called = false
        runner = ->(_cmd : String, _args : Array(String), _chdir : String, _env : Hash(String, String)?, _ctx : JoobQPro::Workflows::ActivityContext?) do
          called = true
          JoobQUI::Workflows::FrontendE2E::CommandOutput.new(0, "", "")
        end

        activity = JoobQUI::Workflows::BuildConsole.new(dir, runner)
        result = activity.perform(JoobQUI::Workflows::BuildConsoleInput.new(skip_build: true), dummy_context("build_console"))

        called.should be_false
        result.built.should be_false
        result.server_entry.should eq(".output/server/index.mjs")
      end
    end

    it "runs pnpm build and returns the build metadata" do
      with_temp_frontend do |dir|
        seen_args = [] of String
        runner = ->(cmd : String, args : Array(String), _chdir : String, _env : Hash(String, String)?, _ctx : JoobQPro::Workflows::ActivityContext?) do
          seen_args << cmd
          seen_args.concat(args)
          JoobQUI::Workflows::FrontendE2E::CommandOutput.new(0, "built", "")
        end

        activity = JoobQUI::Workflows::BuildConsole.new(dir, runner)
        result = activity.perform(JoobQUI::Workflows::BuildConsoleInput.new(skip_build: false), dummy_context("build_console"))

        seen_args.should eq(["pnpm", "build"])
        result.built.should be_true
      end
    end
  end

  describe JoobQUI::Workflows::RunE2ESpec do
    it "rejects unknown spec files or mismatched modes as NonRetryableError" do
      with_temp_frontend do |dir|
        activity = JoobQUI::Workflows::RunE2ESpec.new(dir, live_server: false)

        expect_raises(JoobQPro::Workflows::NonRetryableError, /unknown frontend e2e spec/) do
          activity.perform(JoobQUI::Workflows::RunE2ESpecInput.new(spec: "e2e/unknown.spec.ts", mode: "mock"), dummy_context)
        end

        expect_raises(JoobQPro::Workflows::NonRetryableError, /invalid mode/) do
          activity.perform(JoobQUI::Workflows::RunE2ESpecInput.new(spec: "e2e/smoke.spec.ts", mode: "live"), dummy_context)
        end
      end
    end

    it "parses Playwright JSON report stats and passes isolated port and grep pattern" do
      with_temp_frontend do |dir|
        captured_args = [] of String
        captured_env = nil.as(Hash(String, String)?)
        report = {
          stats: {
            expected:   7,
            unexpected: 0,
            flaky:      1,
            skipped:    0,
            duration:   1842.4,
          },
        }.to_json

        runner = ->(_cmd : String, args : Array(String), _chdir : String, env : Hash(String, String)?, _ctx : JoobQPro::Workflows::ActivityContext?) do
          captured_args = args
          captured_env = env
          JoobQUI::Workflows::FrontendE2E::CommandOutput.new(0, report, "")
        end

        activity = JoobQUI::Workflows::RunE2ESpec.new(dir, runner, live_server: false)
        result = activity.perform(JoobQUI::Workflows::RunE2ESpecInput.new(spec: "e2e/smoke.spec.ts", mode: "mock", grep: "overview"), dummy_context("smoke", 2))

        captured_args.should eq(["exec", "playwright", "test", "e2e/smoke.spec.ts", "--reporter=json", "-g", "overview"])
        captured_env.not_nil!["E2E_PORT"].to_i.should be > 0
        result.passed.should eq(7)
        result.failed.should eq(0)
        result.flaky.should eq(1)
        result.duration_ms.should eq(1842_i64)
        result.attempt.should eq(2)
      end
    end

    it "raises when Playwright reports failed tests" do
      with_temp_frontend do |dir|
        report = {
          stats: {
            expected:   4,
            unexpected: 1,
            flaky:      0,
            skipped:    0,
            duration:   950.0,
          },
        }.to_json

        runner = ->(_cmd : String, _args : Array(String), _chdir : String, _env : Hash(String, String)?, _ctx : JoobQPro::Workflows::ActivityContext?) do
          JoobQUI::Workflows::FrontendE2E::CommandOutput.new(1, report, "1 failed: e2e/flows.spec.ts")
        end

        activity = JoobQUI::Workflows::RunE2ESpec.new(dir, runner, live_server: false)
        expect_raises(Exception, /e2e\/flows\.spec\.ts failed \(exit 1, passed=4, failed=1\)/) do
          activity.perform(JoobQUI::Workflows::RunE2ESpecInput.new(spec: "e2e/flows.spec.ts", mode: "mock"), dummy_context("flows"))
        end
      end
    end

    it "allows 0 matching tests in a spec file when grep is set and Playwright reports No tests found" do
      with_temp_frontend do |dir|
        report = {
          errors: [{message: "Error: No tests found."}],
          stats:  {expected: 0, unexpected: 0, flaky: 0, skipped: 0, duration: 310.0},
        }.to_json

        runner = ->(_cmd : String, _args : Array(String), _chdir : String, _env : Hash(String, String)?, _ctx : JoobQPro::Workflows::ActivityContext?) do
          JoobQUI::Workflows::FrontendE2E::CommandOutput.new(1, report, "")
        end

        activity = JoobQUI::Workflows::RunE2ESpec.new(dir, runner, live_server: false)
        result = activity.perform(JoobQUI::Workflows::RunE2ESpecInput.new(spec: "e2e/smoke.spec.ts", mode: "mock", grep: "pausing is optimistic"), dummy_context("smoke"))
        result.passed.should eq(0)
        result.failed.should eq(0)
      end
    end
  end

  describe JoobQUI::Workflows::SummarizeE2E do
    it "aggregates counts and durations across all specs" do
      build = JoobQUI::Workflows::BuildConsoleResult.new(true, ".output/server/index.mjs", 3200_i64)
      specs = {
        "smoke"         => JoobQUI::Workflows::RunE2ESpecResult.new("e2e/smoke.spec.ts", "mock", 7, 0, 0, 0, 1200_i64, 1),
        "live_contract" => JoobQUI::Workflows::RunE2ESpecResult.new("e2e/live-contract.spec.ts", "live", 12, 0, 1, 2, 2400_i64, 1),
      }
      summary = JoobQUI::Workflows::SummarizeE2E.new.perform(JoobQUI::Workflows::SummarizeE2EInput.new(build, specs), dummy_context("summarize"))

      summary.status.should eq("passed")
      summary.total_specs.should eq(2)
      summary.passed.should eq(19)
      summary.failed.should eq(0)
      summary.flaky.should eq(1)
      summary.skipped.should eq(2)
      summary.build_duration_ms.should eq(3200_i64)
      summary.specs_duration_ms.should eq(3600_i64)
    end
  end
end
