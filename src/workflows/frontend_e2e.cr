require "http/client"
require "json"
require "socket"
require "sync/mutex"
require "joobq/pro"

module JoobQUI::Workflows
  extend JoobQPro::Workflows::DSL

  # Runs the Playwright end-to-end console suite in `frontend/e2e/`: first builds `.output/server/index.mjs`,
  # then fans out across the five mock-mode spec files and `live-contract.spec.ts` in parallel on isolated ports,
  # and finishes with an aggregated summary.
  module FrontendE2E
    FRONTEND_DIR = File.expand_path("../../frontend", __DIR__)

    SPECS = {
      "smoke"             => {"e2e/smoke.spec.ts", "mock"},
      "flows"             => {"e2e/flows.spec.ts", "mock"},
      "workflow_ui"       => {"e2e/workflow-ui.spec.ts", "mock"},
      "workflow_features" => {"e2e/workflow-features.spec.ts", "mock"},
      "workflow_ops"      => {"e2e/workflow-ops.spec.ts", "mock"},
      "live_contract"     => {"e2e/live-contract.spec.ts", "live"},
    }

    ALLOWED_SPECS = SPECS.values.to_h

    record CommandOutput, exit_code : Int32, stdout : String, stderr : String

    alias Runner = Proc(String, Array(String), String, Hash(String, String)?, JoobQPro::Workflows::ActivityContext?, CommandOutput)

    @@port_lock = Sync::Mutex.new
    @@recent_ports = Set(Int32).new

    # Picks an unused loopback port, avoiding handing the same port to two concurrent spec steps before they bind.
    def self.allocate_port : Int32
      @@port_lock.synchronize do
        @@recent_ports.clear if @@recent_ports.size > 64
        20.times do
          server = TCPServer.new("127.0.0.1", 0)
          port = server.local_address.port
          server.close
          return port if @@recent_ports.add?(port)
        end
        raise "could not allocate a unique local port for e2e spec"
      end
    end

    def self.terminate_process(process : Process) : Nil
      return if process.terminated?

      process.terminate
      10.times do
        return if process.terminated?
        sleep 100.milliseconds
      end
      process.terminate(graceful: false) unless process.terminated?
    rescue IO::Error | RuntimeError
    end

    def self.run_command(command : String, args : Array(String), chdir : String,
                         env : Hash(String, String)? = nil,
                         ctx : JoobQPro::Workflows::ActivityContext? = nil) : CommandOutput
      stdout = IO::Memory.new
      stderr = IO::Memory.new
      process = Process.new(command, args, env: env, chdir: chdir,
        output: Process::Redirect::Pipe, error: Process::Redirect::Pipe)
      out_done = ::Channel(Nil).new(1)
      err_done = ::Channel(Nil).new(1)
      wait_done = ::Channel(Process::Status).new(1)

      spawn do
        IO.copy(process.output, stdout)
      rescue
      ensure
        out_done.send(nil)
      end

      spawn do
        IO.copy(process.error, stderr)
      rescue
      ensure
        err_done.send(nil)
      end

      spawn do
        wait_done.send(process.wait)
      end

      status = loop do
        select
        when result = wait_done.receive
          break result
        when timeout(1.second)
          ctx.try(&.heartbeat)
          if ctx.try(&.cancel_requested?)
            terminate_process(process)
            wait_done.receive
            out_done.receive
            err_done.receive
            raise JoobQPro::Workflows::NonRetryableError.new("#{command} cancelled")
          end
        end
      end

      out_done.receive
      err_done.receive
      CommandOutput.new(status.exit_code, stdout.to_s, stderr.to_s)
    end
  end

  struct BuildConsoleInput
    include JSON::Serializable

    getter skip_build : Bool? = nil

    def initialize(@skip_build : Bool? = nil)
    end
  end

  struct BuildConsoleResult
    include JSON::Serializable

    getter built : Bool
    getter server_entry : String
    getter duration_ms : Int64

    def initialize(@built : Bool, @server_entry : String, @duration_ms : Int64)
    end
  end

  struct RunE2ESpecInput
    include JSON::Serializable

    getter spec : String = ""
    getter mode : String = "mock"
    getter grep : String? = nil

    def initialize(@spec : String = "", @mode : String = "mock", @grep : String? = nil)
    end
  end

  struct RunE2ESpecResult
    include JSON::Serializable

    getter spec : String
    getter mode : String
    getter passed : Int32
    getter failed : Int32
    getter flaky : Int32
    getter skipped : Int32
    getter duration_ms : Int64
    getter attempt : Int32

    def initialize(@spec : String, @mode : String, @passed : Int32, @failed : Int32,
                   @flaky : Int32, @skipped : Int32, @duration_ms : Int64, @attempt : Int32)
    end
  end

  struct SummarizeE2EInput
    include JSON::Serializable

    getter build : BuildConsoleResult
    getter specs : Hash(String, RunE2ESpecResult)

    def initialize(@build : BuildConsoleResult, @specs : Hash(String, RunE2ESpecResult))
    end
  end

  struct SummarizeE2EResult
    include JSON::Serializable

    getter status : String
    getter total_specs : Int32
    getter passed : Int32
    getter failed : Int32
    getter flaky : Int32
    getter skipped : Int32
    getter build_duration_ms : Int64
    getter specs_duration_ms : Int64

    def initialize(@status : String, @total_specs : Int32, @passed : Int32, @failed : Int32,
                   @flaky : Int32, @skipped : Int32, @build_duration_ms : Int64, @specs_duration_ms : Int64)
    end
  end

  class BuildConsole
    def initialize(@frontend_dir : String = FrontendE2E::FRONTEND_DIR,
                   @runner : FrontendE2E::Runner = ->FrontendE2E.run_command(String, Array(String), String, Hash(String, String)?, JoobQPro::Workflows::ActivityContext?))
    end

    def perform(input : BuildConsoleInput, ctx : JoobQPro::Workflows::ActivityContext) : BuildConsoleResult
      entry = File.join(@frontend_dir, ".output/server/index.mjs")
      if input.skip_build && File.file?(entry)
        return BuildConsoleResult.new(false, ".output/server/index.mjs", 0_i64)
      end

      started = Time.instant
      output = @runner.call("pnpm", ["build"], @frontend_dir, nil, ctx)
      duration_ms = (Time.instant - started).total_milliseconds.round.to_i64
      unless output.exit_code == 0 && File.file?(entry)
        detail = (output.stderr.presence || output.stdout).lines.last(15).join("\n").strip
        raise "pnpm build failed (exit #{output.exit_code}): #{detail}"
      end

      BuildConsoleResult.new(true, ".output/server/index.mjs", duration_ms)
    end
  end

  class RunE2ESpec
    def initialize(@frontend_dir : String = FrontendE2E::FRONTEND_DIR,
                   @runner : FrontendE2E::Runner = ->FrontendE2E.run_command(String, Array(String), String, Hash(String, String)?, JoobQPro::Workflows::ActivityContext?),
                   @live_server : Bool = true)
    end

    def perform(input : RunE2ESpecInput, ctx : JoobQPro::Workflows::ActivityContext) : RunE2ESpecResult
      validate!(input)
      port = FrontendE2E.allocate_port
      args = ["exec", "playwright", "test", input.spec, "--reporter=json"]
      if pattern = input.grep.try(&.strip.presence)
        args << "-g" << pattern
      end

      output = if input.mode == "live"
                 run_with_live_server(args, port, ctx)
               else
                 @runner.call("pnpm", args, @frontend_dir, {"E2E_PORT" => port.to_s}, ctx)
               end

      parse_result(input, output, ctx.attempt)
    end

    def validate!(input : RunE2ESpecInput) : Nil
      expected_mode = FrontendE2E::ALLOWED_SPECS[input.spec]?
      unless expected_mode
        raise JoobQPro::Workflows::NonRetryableError.new("unknown frontend e2e spec #{input.spec.inspect}")
      end
      unless input.mode == expected_mode
        raise JoobQPro::Workflows::NonRetryableError.new("invalid mode #{input.mode.inspect} for #{input.spec} (expected #{expected_mode})")
      end
      unless File.file?(File.join(@frontend_dir, input.spec))
        raise JoobQPro::Workflows::NonRetryableError.new("missing spec file #{input.spec}")
      end
      unless File.file?(File.join(@frontend_dir, ".output/server/index.mjs"))
        raise JoobQPro::Workflows::NonRetryableError.new("missing built console server .output/server/index.mjs; run build_console first")
      end
    end

    private def run_with_live_server(args : Array(String), port : Int32, ctx : JoobQPro::Workflows::ActivityContext) : FrontendE2E::CommandOutput
      env = {"E2E_LIVE" => "1", "E2E_BASE_URL" => "http://localhost:#{port}"}
      return @runner.call("pnpm", args, @frontend_dir, env, ctx) unless @live_server

      server_env = {"NUXT_PUBLIC_MOCK_MODE" => "false", "NUXT_PUBLIC_MOCK_FAILURE_RATE" => "0", "PORT" => port.to_s}
      server = Process.new("node", [".output/server/index.mjs"], env: server_env, chdir: @frontend_dir,
        output: Process::Redirect::Close, error: Process::Redirect::Close)
      begin
        wait_for_server(port, server, ctx)
        @runner.call("pnpm", args, @frontend_dir, env, ctx)
      ensure
        FrontendE2E.terminate_process(server)
        server.wait rescue nil
      end
    end

    private def wait_for_server(port : Int32, server : Process, ctx : JoobQPro::Workflows::ActivityContext) : Nil
      deadline = Time.instant + 30.seconds
      while Time.instant < deadline
        raise "live-mode console server exited before listening on port #{port}" if server.terminated?
        raise JoobQPro::Workflows::NonRetryableError.new("live-contract server startup cancelled") if ctx.cancel_requested?

        begin
          response = HTTP::Client.get("http://127.0.0.1:#{port}/")
          return if response.status_code < 500
        rescue IO::Error | Socket::Error
        end
        ctx.heartbeat
        sleep 250.milliseconds
      end
      raise "timed out waiting for live-mode console server on port #{port}"
    end

    private def parse_result(input : RunE2ESpecInput, output : FrontendE2E::CommandOutput, attempt : Int32) : RunE2ESpecResult
      passed = 0
      failed = 0
      flaky = 0
      skipped = 0
      duration_ms = 0_i64
      parsed_stats = false

      if report = parse_json_report(output.stdout)
        if stats = report["stats"]?.try(&.as_h?)
          passed = stats["expected"]?.try(&.as_i?) || 0
          failed = stats["unexpected"]?.try(&.as_i?) || 0
          flaky = stats["flaky"]?.try(&.as_i?) || 0
          skipped = stats["skipped"]?.try(&.as_i?) || 0
          duration_ms = stats["duration"]?.try { |val| (val.as_f? || val.as_i64?.try(&.to_f) || 0.0).round.to_i64 } || 0_i64
          parsed_stats = true
        end
      end

      has_grep = !input.grep.try(&.strip.presence).nil?
      no_grep_match = has_grep && parsed_stats && passed == 0 && failed == 0 && no_tests_found?(report)

      if (output.exit_code != 0 && !no_grep_match) || failed > 0 || !parsed_stats
        detail = (output.stderr.presence || output.stdout).lines.last(15).join("\n").strip
        raise "#{input.spec} failed (exit #{output.exit_code}, passed=#{passed}, failed=#{failed}): #{detail}"
      end

      if !has_grep && (passed + flaky) == 0
        raise "#{input.spec} ran 0 passing tests (skipped=#{skipped})"
      end

      RunE2ESpecResult.new(input.spec, input.mode, passed, failed, flaky, skipped, duration_ms, attempt)
    end

    private def no_tests_found?(report : JSON::Any?) : Bool
      errors = report.try(&.["errors"]?).try(&.as_a?) || return false
      !errors.empty? && errors.all? { |err| err["message"]?.try(&.as_s?).try(&.includes?("No tests found")) || false }
    end

    private def parse_json_report(stdout : String) : JSON::Any?
      start = stdout.index('{')
      return unless start

      JSON.parse(stdout[start..])
    rescue JSON::ParseException
      nil
    end
  end

  class SummarizeE2E
    def perform(input : SummarizeE2EInput, ctx : JoobQPro::Workflows::ActivityContext) : SummarizeE2EResult
      passed = 0
      failed = 0
      flaky = 0
      skipped = 0
      specs_duration_ms = 0_i64

      input.specs.each_value do |spec|
        passed += spec.passed
        failed += spec.failed
        flaky += spec.flaky
        skipped += spec.skipped
        specs_duration_ms += spec.duration_ms
      end

      if (passed + flaky) == 0
        raise "frontend-e2e ran 0 passing tests across #{input.specs.size} spec files"
      end

      status = failed == 0 ? "passed" : "failed"
      SummarizeE2EResult.new(status, input.specs.size, passed, failed, flaky, skipped,
        input.build.duration_ms, specs_duration_ms)
    end
  end

  {% for activity in %w[BuildConsole RunE2ESpec SummarizeE2E] %}
    JoobQPro::Workflows.register_activity JoobQUI::Workflows::{{ activity.id }}
  {% end %}

  def self.frontend_e2e : JoobQPro::Workflows::Blueprint
    workflow "frontend-e2e", timeout: 15.minutes do
      query "progress", ref("steps")
      step "build_console", BuildConsole,
        input: {skip_build: input(:skip_build)},
        timeout: 5.minutes,
        heartbeat: 15.seconds

      parallel do
        {% for item in [
                         {"smoke", "e2e/smoke.spec.ts", "mock"},
                         {"flows", "e2e/flows.spec.ts", "mock"},
                         {"workflow_ui", "e2e/workflow-ui.spec.ts", "mock"},
                         {"workflow_features", "e2e/workflow-features.spec.ts", "mock"},
                         {"workflow_ops", "e2e/workflow-ops.spec.ts", "mock"},
                         {"live_contract", "e2e/live-contract.spec.ts", "live"},
                       ] %}
          step {{ item[0] }}, RunE2ESpec,
            input: {spec: {{ item[1] }}, mode: {{ item[2] }}, grep: input(:grep)},
            retry: retry_policy(attempts: 2, initial: 2.seconds),
            timeout: 3.minutes,
            heartbeat: 15.seconds
        {% end %}
      end

      step "summarize", SummarizeE2E, input: {
        build: output(:build_console),
        specs: {
          smoke:             output(:smoke),
          flows:             output(:flows),
          workflow_ui:       output(:workflow_ui),
          workflow_features: output(:workflow_features),
          workflow_ops:      output(:workflow_ops),
          live_contract:     output(:live_contract),
        },
      }
    end
  end
end
