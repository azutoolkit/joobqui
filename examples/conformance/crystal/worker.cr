# Crystal reference worker for script/sdk-conformance (templates/sdks/CONTRACT.md): JoobQ jobs and JoobQ Pro workflows
# running natively, the behaviour the SDKs are measured against. Build from the repository root (it uses lib/).
#
#   worker           run the queues and the workflow worker until SIGTERM/SIGINT
#   produce TYPE JSON MAX_RETRIES   enqueue a job (prints its jid): JoobQ jobs are enqueued by Crystal code
require "http/client"
require "base64"
require "json"
require "digest/sha256"
# region sdk-install
require "joobq"
require "joobq_pro"
# endregion sdk-install

# The harness runs the stack on a Pro key it mints for the run (script/fixtures/mint_pro_key.cr) and hands the key
# that verifies it in JOOBQ_PRO_PUBLIC_KEYS. The server trusts it through its own licensing code; this worker is plain
# joobq_pro, which knows only its embedded keys, so it is told here. joobq_pro refuses the replacement in production.
if keys = ENV["JOOBQ_PRO_PUBLIC_KEYS"]?.try(&.strip.presence)
  JoobQPro::Licensing.trusted_keys = Hash(String, String).from_json(keys).transform_values { |key| Base64.decode(key) }
  JoobQPro::Licensing.validate_license!
end

# region wf-non-retryable-error
# A failure the `nonretry` workflow lists as non-retryable (top level: its class name is the error type, as the SDKs').
class CardDeclined < Exception
end

# endregion wf-non-retryable-error

module Conf
  LANG      = ENV["CONF_LANG"]? || "crystal"
  QUEUE     = ENV["CONF_QUEUE"]? || "conf-crystal"
  SEALED    = "#{QUEUE}-sealed"
  RESULTS   = ENV["CONF_RESULTS_QUEUE"]? || "conf-results-crystal"
  WORKER_ID = ENV["CONF_WORKER_ID"]? || "conf-crystal"

  def self.now_ms : Int64
    Time.utc.to_unix_ms
  end

  # Results go to the harness's sink queue through the gateway (that queue has no Crystal job class).
  def self.report(scenario : String, probe : String, values = {} of String => JSON::Any) : Nil
    body = {"scenario" => JSON::Any.new(scenario), "probe" => JSON::Any.new(probe), "now_ms" => JSON::Any.new(now_ms)}.merge(values)
    headers = HTTP::Headers{"Authorization" => "Bearer #{ENV["JOOBQ_SDK_TOKEN"]}", "Content-Type" => "application/json"}
    HTTP::Client.post("#{ENV["JOOBQ_GATEWAY_URL"]}/api/v1/sdk/jobs", headers: headers,
      body: {queue: RESULTS, job_type: "conf.result", payload: body}.to_json)
  end

  def self.any(v) : JSON::Any
    JSON.parse(v.to_json)
  end

  # One job class dispatching on `kind`: a JoobQ queue runs a single job class.
  # region job-define
  struct ConfJob
    include JoobQ::Job

    @queue = QUEUE
    @retries = 3
    @max_retries = 3
    @expires = 1.day.from_now.to_unix_ms
    # endregion job-define

    property kind : String = ""
    property probe : String = ""
    property x : Int64 = 0
    property ms : Int64 = 2500
    property card_number : String = ""
    property enqueued_before_ms : Int64 = 0_i64

    def initialize
    end

    def initialize(@kind, @probe, @x = 0_i64, @ms = 2500_i64, @card_number = "", @enqueued_before_ms = 0_i64, retries : Int32 = 3)
      @retries = retries
      @max_retries = retries
    end

    def attempt : Int32
      max_retries - retries + 1
    end

    def perform
      case kind
      when "conf.context" then Conf.report("context", probe, {"x" => Conf.any(x)})
        # region job-retry
      when "conf.retry"
        raise "transient failure on attempt #{attempt}" if attempt < 3
        Conf.report("retry", probe, {"attempt" => Conf.any(attempt)})
      when "conf.dead"
        Conf.report("dead_attempt", probe)
        raise JoobQ::NonRetryableError.new("permanent failure #{probe}")
        # endregion job-retry
      when "conf.exhaust" then raise "always failing #{probe}"
        # region job-delay
      when "conf.produce"
        before = Conf.now_ms # before the call: the delay counts from when the job is stored
        jid = SealedJob.delay(for: 1.5.seconds, probe: probe, card_number: card_number, enqueued_before_ms: before)
        Conf.report("produce", probe, {"jid" => Conf.any(jid.to_s)})
        # endregion job-delay
      when "conf.slow"
        sleep ms.milliseconds
        Conf.report("slow", probe)
      when "conf.produce_runat"
        before = Conf.now_ms # before the call: the job is scheduled at the absolute run_at (now + 1500 ms)
        jid = ConfJob.delay(for: 1.5.seconds, kind: "conf.runat", probe: probe, enqueued_before_ms: before)
        Conf.report("produce_runat", probe, {"jid" => Conf.any(jid.to_s)})
      when "conf.runat"
        Conf.report("runat", probe, {"enqueued_before_ms" => Conf.any(enqueued_before_ms)})
      else raise "unknown kind #{kind}"
      end
    end
  end

  # region job-sealed
  struct SealedJob
    include JoobQ::Job

    @queue = SEALED
    @retries = 3
    @max_retries = 3
    @expires = 1.day.from_now.to_unix_ms

    property probe : String = ""
    property enqueued_before_ms : Int64 = 0_i64
    encrypted_property card_number : String = "", job_name: "Conf::SealedJob"

    def initialize
    end

    def initialize(@probe : String, @card_number : String, @enqueued_before_ms : Int64 = 0_i64)
    end

    def perform
      Conf.report("sealed", probe, {"card_sha256" => Conf.any(Digest::SHA256.hexdigest(card_number)), "enqueued_before_ms" => Conf.any(enqueued_before_ms)})
    end
  end

  # endregion job-sealed

  extend JoobQPro::Workflows::DSL

  class StepA
    def perform(input : JSON::Any, ctx : JoobQPro::Workflows::ActivityContext) : JSON::Any
      Conf.any({doubled: input["x"].as_i64 * 2})
    end
  end

  class StepB
    def perform(input : JSON::Any, ctx : JoobQPro::Workflows::ActivityContext) : JSON::Any
      Conf.any({plus_one: input["v"].as_i64 + 1})
    end
  end

  class Flaky
    def perform(input : JSON::Any, ctx : JoobQPro::Workflows::ActivityContext) : JSON::Any
      calls = ctx.attempt # the engine retries the step: its attempt number counts the calls
      raise "flaky call #{calls}" if calls < 3
      Conf.any({calls: calls})
    end
  end

  class Reserve
    def perform(input : JSON::Any, ctx : JoobQPro::Workflows::ActivityContext) : JSON::Any
      Conf.any({reservation: "res-#{input["probe"].as_s}"})
    end
  end

  class Release
    def perform(input : JSON::Any, ctx : JoobQPro::Workflows::ActivityContext) : JSON::Any
      Conf.any({released: input})
    end
  end

  class Charge
    def perform(input : JSON::Any, ctx : JoobQPro::Workflows::ActivityContext) : JSON::Any
      raise JoobQPro::Workflows::NonRetryableError.new("card declined")
    end
  end

  class One
    def perform(input : JSON::Any, ctx : JoobQPro::Workflows::ActivityContext) : JSON::Any
      Conf.any({v: 1})
    end
  end

  class Two
    def perform(input : JSON::Any, ctx : JoobQPro::Workflows::ActivityContext) : JSON::Any
      Conf.any({v: 2})
    end
  end

  class Join
    def perform(input : JSON::Any, ctx : JoobQPro::Workflows::ActivityContext) : JSON::Any
      Conf.any({sum: input["a"].as_i64 + input["b"].as_i64})
    end
  end

  class Ok
    def perform(input : JSON::Any, ctx : JoobQPro::Workflows::ActivityContext) : JSON::Any
      Conf.any({ok: true})
    end
  end

  class Approved
    def perform(input : JSON::Any, ctx : JoobQPro::Workflows::ActivityContext) : JSON::Any
      Conf.any({approved_by: input["by"]})
    end
  end

  class Now
    def perform(input : JSON::Any, ctx : JoobQPro::Workflows::ActivityContext) : JSON::Any
      Conf.any({now_ms: Conf.now_ms})
    end
  end

  class First
    def perform(input : JSON::Any, ctx : JoobQPro::Workflows::ActivityContext) : JSON::Any
      Conf.any({attempt: ctx.attempt, pid: Process.pid})
    end
  end

  class Slow
    def perform(input : JSON::Any, ctx : JoobQPro::Workflows::ActivityContext) : JSON::Any
      sleep 60.seconds if ctx.attempt == 1
      Conf.any({attempt: ctx.attempt})
    end
  end

  class Branch
    def perform(input : JSON::Any, ctx : JoobQPro::Workflows::ActivityContext) : JSON::Any
      start = Conf.now_ms
      sleep 1500.milliseconds
      Conf.any({start_ms: start, end_ms: Conf.now_ms})
    end
  end

  class Doubled
    def perform(input : JSON::Any, ctx : JoobQPro::Workflows::ActivityContext) : JSON::Any
      Conf.any({doubled: input["x"].as_i64 * 2})
    end
  end

  class Timed
    def perform(input : JSON::Any, ctx : JoobQPro::Workflows::ActivityContext) : JSON::Any
      start = Conf.now_ms
      sleep 300.milliseconds
      Conf.any({start_ms: start, end_ms: Conf.now_ms})
    end
  end

  class Declined
    def perform(input : JSON::Any, ctx : JoobQPro::Workflows::ActivityContext) : JSON::Any
      raise CardDeclined.new("card declined")
    end
  end

  # region wf-heartbeat-activity
  # Attempt 1 never beats and is timed out by its heartbeat; attempt 2 beats and finishes.
  class Beating
    def perform(input : JSON::Any, ctx : JoobQPro::Workflows::ActivityContext) : JSON::Any
      if ctx.attempt == 1
        sleep 6.seconds
      else
        10.times do
          ctx.heartbeat
          sleep 200.milliseconds
        end
      end
      Conf.any({attempt: ctx.attempt})
    end
  end

  # endregion wf-heartbeat-activity

  class Sleepy
    def perform(input : JSON::Any, ctx : JoobQPro::Workflows::ActivityContext) : JSON::Any
      sleep 4.seconds
      Conf.any({ok: true})
    end
  end

  class Check
    def perform(input : JSON::Any, ctx : JoobQPro::Workflows::ActivityContext) : JSON::Any
      Conf.any({go: false, yes: true})
    end
  end

  class Pre
    def perform(input : JSON::Any, ctx : JoobQPro::Workflows::ActivityContext) : JSON::Any
      Conf.any({x: 5})
    end
  end

  class Count
    def perform(input : JSON::Any, ctx : JoobQPro::Workflows::ActivityContext) : JSON::Any
      n = input["n"].as_i64 + 1
      Conf.any({n: n, more: n < 3})
    end
  end

  class ReleaseHold
    def perform(input : JSON::Any, ctx : JoobQPro::Workflows::ActivityContext) : JSON::Any
      Conf.any({released_hold: input})
    end
  end

  # region wf-scope-activity
  # Runs until its scope is cancelled: ctx.cancel_requested? turns true once a cancel was asked for.
  class LongStep
    def perform(input : JSON::Any, ctx : JoobQPro::Workflows::ActivityContext) : JSON::Any
      150.times do
        ctx.heartbeat
        return Conf.any({stopped: true}) if ctx.cancel_requested?
        sleep 200.milliseconds
      end
      Conf.any({stopped: false})
    end
  end

  # endregion wf-scope-activity

  # region wf-update-handler
  class Rename
    def perform(input : JSON::Any, ctx : JoobQPro::Workflows::ActivityContext) : JSON::Any
      Conf.any({renamed: input["name"]})
    end
  end

  # endregion wf-update-handler

  {% for a in %w[StepA StepB Flaky Reserve Release Charge One Two Join Ok Approved Now First Slow Branch Doubled Timed Declined Beating Sleepy Check Pre Count ReleaseHold LongStep Rename] %}
    JoobQPro::Workflows.register_activity Conf::{{ a.id }}, "conf.{{ a.id.underscore }}"
  {% end %}

  def self.blueprints : Array(JoobQPro::Workflows::Blueprint)
    [
      # region wf-steps
      workflow "conf-steps-#{LANG}" do
        step "a", StepA, input: {x: input(:x)}
        step "b", StepB, input: {v: ref("steps.a.output.doubled")}
      end,
      # endregion wf-steps
      # region wf-retry
      workflow "conf-retry-#{LANG}" do
        step "flaky", Flaky, retry: retry_policy(attempts: 3, initial: 100.milliseconds)
      end,
      # endregion wf-retry
      # region wf-saga
      workflow "conf-saga-#{LANG}" do
        step "reserve", Reserve, input: {probe: input(:probe)}, compensate: compensation(Release, input: ref("steps.reserve.output.reservation"))
        step "charge", Charge
      end,
      # endregion wf-saga
      # region wf-parallel
      workflow "conf-parallel-#{LANG}" do
        parallel do
          step "p1", One
          step "p2", Two
        end
        step "join", Join, input: {a: ref("steps.p1.output.v"), b: ref("steps.p2.output.v")}
      end,
      # endregion wf-parallel
      # region wf-signal
      workflow "conf-signal-#{LANG}" do
        step "before", Ok
        wait_for "approval", signal: "approve", timeout: 60.seconds
        step "after", Approved, input: {by: ref("steps.approval.output.by")}
      end,
      # endregion wf-signal
      # region wf-timer
      workflow "conf-timer-#{LANG}" do
        timer "pause", for: 3.seconds
        step "after", Now
      end,
      # endregion wf-timer
      workflow "conf-resume-#{LANG}" do
        step "first", First
        step "slow", Slow, retry: retry_policy(attempts: 3, initial: 100.milliseconds), heartbeat: 4.seconds
      end,
      workflow "conf-overlap-#{LANG}" do
        parallel do
          step "s1", Branch
          step "s2", Branch
        end
      end,
      # region wf-query
      workflow "conf-query-#{LANG}" do
        step "a", Doubled, input: {x: input(:x)}
        wait_for "hold", signal: "release", timeout: 60.seconds
        step "b", Ok
        query "doubled", ref("steps.a.output.doubled")
        query "who", ref("input.who")
        query "released_by", ref("steps.hold.output.by")
      end,
      # endregion wf-query
      workflow "conf-blueprint-#{LANG}" do
        step "first", Ok, retry: retry_policy(attempts: 2, initial: 100.milliseconds)
        parallel do
          step "left", Ok
          step "right", Ok
        end
        wait_for "gate", signal: "go", timeout: 60.seconds
        step "last", Ok
      end,
      # region wf-after
      workflow "conf-after-#{LANG}" do
        parallel do
          step "a1", Timed
          step "a2", Timed, after: ["a1"]
        end
      end,
      # endregion wf-after
      # region wf-non-retryable
      workflow "conf-nonretry-#{LANG}" do
        step "decline", Declined, retry: retry_policy(attempts: 5, initial: 10.milliseconds, non_retryable: ["CardDeclined"])
      end,
      # endregion wf-non-retryable
      # region wf-heartbeat
      workflow "conf-heartbeat-#{LANG}" do
        step "beat", Beating, heartbeat: 2500.milliseconds, retry: retry_policy(attempts: 2, initial: 10.milliseconds)
      end,
      # endregion wf-heartbeat
      # region wf-timeout
      workflow "conf-deadline-#{LANG}", timeout: 1500.milliseconds do
        step "slow", Sleepy
      end,
      # endregion wf-timeout
      # region wf-only-if
      workflow "conf-cond-#{LANG}" do
        step "check", Check
        step "skipped", Ok, only_if: ref("steps.check.output.go")
        step "ran", Ok, only_if: ref("steps.check.output.yes")
      end,
      # endregion wf-only-if
      # region wf-child
      workflow "conf-parent-#{LANG}" do
        step "pre", Pre
        child "kid", "conf-steps-#{LANG}", input: {x: ref("steps.pre.output.x")}
      end,
      # endregion wf-child
      # region wf-continue-as-new
      workflow "conf-loop-#{LANG}" do
        step "count", Count, input: {n: input(:n)}
        continue_as_new input: {n: ref("steps.count.output.n")}, only_if: ref("steps.count.output.more")
      end,
      # endregion wf-continue-as-new
      # region wf-wait-compensation
      workflow "conf-waitsaga-#{LANG}" do
        timer "hold", for: 300.milliseconds, compensate: compensation(ReleaseHold, input: ref("steps.hold.output"))
        step "charge", Charge
      end,
      # endregion wf-wait-compensation
      # region wf-scope
      workflow "conf-scoped-#{LANG}" do
        scope "optional" do
          step "long", LongStep, heartbeat: 5.seconds
        end
        step "after", Ok
      end,
      workflow "conf-shield-#{LANG}" do
        step "charge", Charge
        scope "cleanup", non_cancellable: true do
          step "tidy", Ok
        end
      end,
      # endregion wf-scope
      # region wf-update
      workflow "conf-upd-#{LANG}" do
        wait_for "hold", signal: "go", timeout: 60.seconds
        update "rename", Rename, validate: ref("update.input.name"), message: "name is required"
        update "echo", result: {got: ref("update.input")}
      end,
      # endregion wf-update
      # region wf-change-gate
      workflow "conf-gated-#{LANG}" do
        change "fmt", max: 2
        step "old_way", Ok, gate: JoobQPro::Workflows::VersionGate.new("fmt", max: 1)
        step "new_way", Ok, gate: JoobQPro::Workflows::VersionGate.new("fmt", min: 2)
      end,
      # endregion wf-change-gate
    ]
  end
end

# JoobQ.forge starts the queues of QueueFactory (what the YAML configuration builds), so they are added there.
JoobQ::QueueFactory.register_job_type(Conf::ConfJob)
JoobQ::QueueFactory.register_job_type(Conf::SealedJob)
JoobQ::QueueFactory.queues[Conf::QUEUE] = JoobQ::QueueFactory.create_queue(Conf::QUEUE, Conf::ConfJob.name, 8)
JoobQ::QueueFactory.queues[Conf::SEALED] = JoobQ::QueueFactory.create_queue(Conf::SEALED, Conf::SealedJob.name, 2)
if keys = ENV["JOOBQUI_PAYLOAD_KEYS"]?
  JoobQ.config.payload_keys = JoobQ::Encryption::Keys.parse(keys, "JOOBQUI_PAYLOAD_KEYS")
end

case ARGV[0]?
when "produce"
  type, raw, retries = ARGV[1], JSON.parse(ARGV[2]), ARGV[3].to_i
  job = Conf::ConfJob.new(type, raw["probe"].as_s, raw["x"]?.try(&.as_i64?) || 0_i64, raw["ms"]?.try(&.as_i64?) || 2500_i64,
    raw["card_number"]?.try(&.as_s?) || "", retries)
  JoobQ.add(job)
  puts job.jid
else
  # region worker
  worker = JoobQPro::Workflows::Worker.new(activity_workers: 8)
  Conf.blueprints.each { |bp| worker.register(bp) }
  worker.start
  registry = JoobQ::WorkerRegistry.new(id: Conf::WORKER_ID)
  registry.start
  spawn { JoobQ.forge(trap_signals: false) }
  stop = Channel(Nil).new
  {Signal::INT, Signal::TERM}.each { |sig| sig.trap { stop.send(nil) } }
  stop.receive
  worker.stop
  JoobQ.shutdown
  registry.stop
  # endregion worker
end
