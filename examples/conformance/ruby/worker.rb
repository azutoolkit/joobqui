# Ruby conformance worker (script/sdk-conformance, templates/sdks/CONTRACT.md).
require "digest"
# region sdk-install
require_relative "../../../sdks/ruby/lib/joobq"
# endregion sdk-install

LANG = ENV.fetch("CONF_LANG")
QUEUE = ENV.fetch("CONF_QUEUE")
WF_QUEUE = ENV.fetch("CONF_WF_QUEUE")
RESULTS = ENV.fetch("CONF_RESULTS_QUEUE")
WORKER_ID = ENV.fetch("CONF_WORKER_ID")

# worker_middleware: task id -> what ran, in order. Module state, as an application keeps its own.
module Traces
  @traces = {}
  @lock = Mutex.new

  def self.add(task_id, mark)
    @lock.synchronize { (@traces[task_id] ||= []) << mark }
  end

  def self.of(task_id)
    @lock.synchronize { (@traces[task_id] || []).dup }
  end
end

def now_ms = (Time.now.to_f * 1000).to_i

def report(ctx, scenario, payload, **values)
  ctx.enqueue_job(queue: RESULTS, job_type: "conf.result",
                  payload: { scenario: scenario, probe: payload["probe"], now_ms: now_ms, **values })
end

# region job-define
class ContextJob
  include JoobQ::Job
  job_name "conf.context"
  queue QUEUE
  def self.perform(p, ctx) = report(ctx, "context", p, tenant: ctx.context["tenant_id"], x: p["x"])
end
# endregion job-define

# region job-retry
class RetryJob
  include JoobQ::Job
  job_name "conf.retry"
  queue QUEUE
  retries 3
  def self.perform(p, ctx)
    raise "transient failure on attempt #{ctx.attempt}" if ctx.attempt < 3

    report(ctx, "retry", p, attempt: ctx.attempt)
  end
end

class DeadJob
  include JoobQ::Job
  job_name "conf.dead"
  queue QUEUE
  def self.perform(p, ctx)
    report(ctx, "dead_attempt", p)
    raise JoobQ::NonRetryableError, "permanent failure #{p['probe']}"
  end
end
# endregion job-retry

class ExhaustJob
  include JoobQ::Job
  job_name "conf.exhaust"
  queue QUEUE
  retries 1
  def self.perform(p, _ctx) = raise("always failing #{p['probe']}")
end

# region job-sealed
class SealedJob
  include JoobQ::Job
  job_name "conf.sealed"
  queue QUEUE
  encrypted_fields "card_number"
  def self.perform(p, ctx)
    report(ctx, "sealed", p, card_sha256: Digest::SHA256.hexdigest(p["card_number"]), enqueued_before_ms: p["enqueued_before_ms"])
  end
end
# endregion job-sealed

# region job-delay
class ProduceJob
  include JoobQ::Job
  job_name "conf.produce"
  queue QUEUE
  def self.perform(p, ctx)
    before = now_ms # before the call: the gateway counts the delay from when it receives it
    res = ctx.enqueue(SealedJob, { probe: p["probe"], card_number: p["card_number"], enqueued_before_ms: before }, delay_ms: 1500)
    report(ctx, "produce", p, jid: res["jid"])
  end
end
# endregion job-delay

class RunatJob
  include JoobQ::Job
  job_name "conf.runat"
  queue QUEUE
  def self.perform(p, ctx) = report(ctx, "runat", p, enqueued_before_ms: p["enqueued_before_ms"])
end

# region job-run-at
class ProduceRunatJob
  include JoobQ::Job
  job_name "conf.produce_runat"
  queue QUEUE
  def self.perform(p, ctx)
    before = now_ms # before the call: the gateway schedules the job to run at run_at_ms
    res = ctx.enqueue(RunatJob, { probe: p["probe"], enqueued_before_ms: before }, run_at_ms: before + 1500)
    report(ctx, "produce_runat", p, jid: res["jid"])
  end
end
# endregion job-run-at

class OptJob
  include JoobQ::Job
  job_name "conf.opt"
  queue QUEUE
  def self.perform(p, ctx) = report(ctx, "opt", p, tag: p["tag"])
end

# region job-options
class ProduceOptionsJob
  include JoobQ::Job
  job_name "conf.produce_options"
  queue QUEUE
  def self.perform(p, ctx)
    key = "optkey-#{p['probe']}"
    ctx.enqueue(OptJob, { probe: p["probe"], tag: "first" },
                expires_ms: 3_600_000, timeout_ms: 60_000, unique_key: key, unique_ttl_ms: 60_000)
    ctx.enqueue(OptJob, { probe: p["probe"], tag: "second" }, unique_key: key, unique_ttl_ms: 60_000)
    report(ctx, "produce_options", p)
  end
end
# endregion job-options

class SchedJob
  include JoobQ::Job
  job_name "conf.sched"
  queue QUEUE
  def self.perform(p, ctx) = report(ctx, "sched", p)
end

# region schedule
class RegisterSchedJob
  include JoobQ::Job
  job_name "conf.register_sched"
  queue QUEUE
  def self.perform(p, ctx)
    probe = p["probe"]
    res = ctx.register_schedule("conf-sched-#{LANG}-#{probe}", "conf.sched", QUEUE,
                                every: "3 seconds", payload: { probe: probe })
    report(ctx, "register_sched", p, id: res["id"])
  end
end
# endregion schedule

# region rate-limit
class RateLimitJob
  include JoobQ::Job
  job_name "conf.ratelimit"
  queue QUEUE
  def self.perform(p, ctx)
    key = "rl-#{p['probe']}"
    r1 = ctx.rate_limit(key, 2, 60_000)
    r2 = ctx.rate_limit(key, 2, 60_000)
    r3 = ctx.rate_limit(key, 2, 60_000)
    report(ctx, "ratelimit", p, allowed1: r1["allowed"], allowed2: r2["allowed"],
                                allowed3: r3["allowed"], retry3: r3["retry_after_ms"])
  end
end
# endregion rate-limit

class BatchMemberJob
  include JoobQ::Job
  job_name "conf.batchmember"
  queue QUEUE
  def self.perform(p, _ctx)
    raise "batch member failed on purpose" if p["fail"]

    { n: p["n"] }
  end
end

# region batch
class ProduceBatchJob
  include JoobQ::Job
  job_name "conf.produce_batch"
  queue QUEUE
  def self.perform(p, ctx)
    probe = p["probe"]
    members = [1, 2, 3].map do |n|
      { queue: QUEUE, job_type: "conf.batchmember", payload: { probe: probe, n: n, fail: n == 3 }, max_retries: 0 }
    end
    done = { queue: QUEUE, job_type: "conf.batchdone", payload: { probe: probe } }
    res = ctx.create_batch(members, on_complete: done, on_failure: done, description: "conformance #{probe}")
    report(ctx, "produce_batch", p, batch_id: res["batch_id"], total: res["total"])
  end
end

class BatchDoneJob
  include JoobQ::Job
  job_name "conf.batchdone"
  queue QUEUE
  def self.perform(p, ctx)
    batch = p["batch"] # {id, kind, total, succeeded, failed}
    status = ctx.get_batch(batch["id"])["status"]
    report(ctx, "batchdone", p, kind: batch["kind"], total: batch["total"], succeeded: batch["succeeded"],
                                failed: batch["failed"], status: status)
  end
end
# endregion batch

# region client-reads
class WfClientJob
  include JoobQ::Job
  job_name "conf.wfclient"
  queue QUEUE
  def self.perform(p, ctx)
    wf = p["wf_id"]
    doubled = ctx.query_workflow(wf, "doubled")
    run = ctx.describe_workflow(wf)
    events = ctx.workflow_history(wf)
    changed = ctx.upsert_workflow_attributes(wf, set: { conf_tag: p["probe"] })
    ctx.signal_workflow(id: wf, name: "release", payload: { by: p["probe"] })
    result = ctx.workflow_result(wf, wait_ms: 20_000)
    report(ctx, "wfclient", p, doubled: doubled, status: run["status"], closed: run["closed"],
                               events: events.size, tag: (changed["attributes"] || {})["conf_tag"],
                               result_status: result["status"], result_closed: result["closed"])
  end
end
# endregion client-reads

# region wf-update-client
class WfUpdateJob
  include JoobQ::Job
  job_name "conf.wfupdate"
  queue QUEUE
  def self.perform(p, ctx)
    outcome = ctx.update_workflow(p["wf_id"], "echo", input: { v: p["probe"] }, wait_ms: 10_000)
    report(ctx, "wfupdate", p, status: outcome["status"], got: (outcome["result"] || {})["got"])
  end
end
# endregion wf-update-client

class UniqueSlowJob
  include JoobQ::Job
  job_name "conf.uniqueslow"
  queue QUEUE
  def self.perform(p, ctx)
    sleep 2
    report(ctx, "uniqueslow", p, n: p["n"])
  end
end

# region job-unique-mode
class ProduceUniqueJob
  include JoobQ::Job
  job_name "conf.produce_unique"
  queue QUEUE
  def self.perform(p, ctx)
    key = "um-#{p['probe']}"
    ctx.enqueue_job(queue: QUEUE, job_type: "conf.uniqueslow", payload: { probe: p["probe"], n: 1 },
                    unique_key: key, unique_mode: "until_executed")
    ctx.enqueue_job(queue: QUEUE, job_type: "conf.uniqueslow", payload: { probe: p["probe"], n: 2 },
                    unique_key: key, unique_mode: "until_executed")
    report(ctx, "produce_unique", p)
  end
end
# endregion job-unique-mode

class ReenqueueUniqueJob
  include JoobQ::Job
  job_name "conf.reenqueue_unique"
  queue QUEUE
  def self.perform(p, ctx)
    key = "um-#{p['probe']}"
    ctx.enqueue_job(queue: QUEUE, job_type: "conf.uniqueslow", payload: { probe: p["probe"], n: 3 },
                    unique_key: key, unique_mode: "until_executed")
    report(ctx, "reenqueue_unique", p)
  end
end

class SlowJob
  include JoobQ::Job
  job_name "conf.slow"
  queue QUEUE
  def self.perform(p, ctx)
    sleep((p["ms"] || 2500) / 1000.0)
    report(ctx, "slow", p)
  end
end

MW_TASKS = %w[conf.mw conf.mw_skip].freeze

# region middleware
# Outer middleware: runs first, reports what ran inside it and the output it got back.
M1 = lambda do |ctx, nxt|
  next nxt.call unless MW_TASKS.include?(ctx.task["name"])

  Traces.add(ctx.task["id"], "m1")
  out = nxt.call
  report(ctx, "mw", ctx.task["payload"], trace: Traces.of(ctx.task["id"]), output: out)
  out
end

# Inner middleware: wraps conf.mw's output; short-circuits conf.mw_skip without calling next.
M2 = lambda do |ctx, nxt|
  next nxt.call unless MW_TASKS.include?(ctx.task["name"])

  Traces.add(ctx.task["id"], "m2")
  next({ skipped: true }) if ctx.task["name"] == "conf.mw_skip"

  { wrapped: nxt.call }
end
# endregion middleware

class MwJob
  include JoobQ::Job
  job_name "conf.mw"
  queue QUEUE
  def self.perform(_p, ctx)
    Traces.add(ctx.task["id"], "handler")
    { x: 1 }
  end
end

class MwSkipJob
  include JoobQ::Job
  job_name "conf.mw_skip"
  queue QUEUE
  def self.perform(p, ctx)
    report(ctx, "mw_skip_ran", p) # must never run: M2 does not call next
    { ran: true }
  end
end

include JoobQ::DSL

OK = ->(_i, _ctx) { { ok: true } }
BRANCH = lambda { |_i, _ctx|
  start = now_ms
  sleep 1.5
  { start_ms: start, end_ms: now_ms }
}

# region wf-non-retryable-error
# A failure the `nonretry` workflow lists as non-retryable: defined at the top level, so its class name (the error type
# the worker reports and the engine matches) is exactly "CardDeclined".
class CardDeclined < StandardError; end
# endregion wf-non-retryable-error

TIMED = lambda { |_i, _ctx|
  start = now_ms
  sleep 0.3
  { start_ms: start, end_ms: now_ms }
}

# region wf-heartbeat-activity
# Attempt 1 never beats and is timed out by heartbeat_ms; attempt 2 beats and finishes.
BEATING = lambda { |_i, ctx|
  if ctx.attempt == 1
    sleep 6
    next { attempt: ctx.attempt }
  end
  10.times do
    ctx.heartbeat
    sleep 0.2
  end
  { attempt: ctx.attempt }
}
# endregion wf-heartbeat-activity

# The `saga` and `waitsaga` workflows' failing step: a non-retryable error, so compensation runs at once.
CHARGE = ->(_i, _ctx) { raise JoobQ::NonRetryableError, "card declined" }
CHECK = ->(_i, _ctx) { { go: false, yes: true } }
PRE = ->(_i, _ctx) { { x: 5 } }
COUNT = lambda { |i, _ctx|
  n = i["n"] + 1
  { n: n, more: n < 3 }
}
RELEASE_HOLD = ->(i, _ctx) { { released_hold: i } }

# region wf-scope-activity
# Runs until its scope is cancelled: ctx.heartbeat answers true once a cancel was asked for.
LONG_STEP = lambda { |_i, ctx|
  150.times do
    return { stopped: true } if ctx.heartbeat

    sleep 0.2
  end
  { stopped: false }
}
# endregion wf-scope-activity

# region wf-update-handler
RENAME = ->(i, _ctx) { { renamed: i["name"] } }
# endregion wf-update-handler

def wf(kind, **opts) = JoobQ::WorkflowBlueprint.new("conf-#{kind}-#{LANG}", task_queue: WF_QUEUE, **opts)

workflows = [
  # region wf-steps
  wf("steps")
    .step("a", ->(i, ctx) { { doubled: i["x"] * 2, tenant: ctx.context["tenant_id"] } }, input: { x: input("x") })
    .step("b", ->(i, _ctx) { { plus_one: i["v"] + 1 } }, input: { v: output("a", "doubled") }),
  # endregion wf-steps
  # region wf-retry
  wf("retry").step("flaky", lambda { |_i, ctx|
    calls = ctx.attempt # the engine retries the step: its attempt number counts the calls
    raise "flaky call #{calls}" if calls < 3

    { calls: calls }
  }, retry: retry_policy(attempts: 3, initial_ms: 100)),
  # endregion wf-retry
  # region wf-saga
  wf("saga")
    .step("reserve", ->(i, _ctx) { { reservation: "res-#{i['probe']}" } }, input: { probe: input("probe") },
                                                                           compensate: compensation(->(i, _ctx) { { released: i } }, input: output("reserve", "reservation")))
    .step("charge", CHARGE),
  # endregion wf-saga
  # region wf-parallel
  wf("parallel")
    .parallel { step("p1", ->(_i, _c) { { v: 1 } }); step("p2", ->(_i, _c) { { v: 2 } }) }
    .step("join", ->(i, _ctx) { { sum: i["a"] + i["b"] } }, input: { a: output("p1", "v"), b: output("p2", "v") }),
  # endregion wf-parallel
  # region wf-signal
  wf("signal")
    .step("before", ->(_i, _ctx) { { ok: true } })
    .wait_for("approval", signal: "approve", timeout_ms: 60_000)
    .step("after", ->(i, _ctx) { { approved_by: i["by"] } }, input: { by: output("approval", "by") }),
  # endregion wf-signal
  # region wf-timer
  wf("timer").timer("pause", for_ms: 3000).step("after", ->(_i, _ctx) { { now_ms: now_ms } }),
  # endregion wf-timer
  wf("resume")
    .step("first", ->(_i, ctx) { { attempt: ctx.attempt, pid: Process.pid } })
    .step("slow", lambda { |_i, ctx|
      sleep 60 if ctx.attempt == 1
      { attempt: ctx.attempt }
    }, retry: retry_policy(attempts: 3, initial_ms: 100)),
  wf("overlap").parallel { step("s1", BRANCH); step("s2", BRANCH) },
  # region wf-query
  wf("query")
    .step("a", ->(i, _ctx) { { doubled: i["x"] * 2 } }, input: { x: input("x") })
    .wait_for("hold", signal: "release", timeout_ms: 60_000)
    .step("b", OK)
    .query("doubled", output("a", "doubled"))
    .query("who", input("who"))
    .query("released_by", output("hold", "by")),
  # endregion wf-query
  wf("blueprint")
    .step("first", OK, retry: retry_policy(attempts: 2, initial_ms: 100))
    .parallel { step("left", OK); step("right", OK) }
    .wait_for("gate", signal: "go", timeout_ms: 60_000)
    .step("last", OK),
  # region wf-after
  wf("after").parallel { step("a1", TIMED); step("a2", TIMED, after: ["a1"]) },
  # endregion wf-after
  # region wf-non-retryable
  wf("nonretry").step("decline", ->(_i, _ctx) { raise CardDeclined, "card declined" },
                      retry: retry_policy(attempts: 5, initial_ms: 10, non_retryable: ["CardDeclined"])),
  # endregion wf-non-retryable
  # region wf-heartbeat
  wf("heartbeat").step("beat", BEATING, heartbeat_ms: 2500, retry: retry_policy(attempts: 2, initial_ms: 10)),
  # endregion wf-heartbeat
  # region wf-timeout
  wf("deadline", timeout_ms: 1500).step("slow", lambda { |_i, _ctx|
    sleep 4
    { ok: true }
  }),
  # endregion wf-timeout
  # region wf-only-if
  wf("cond").step("check", CHECK).step("skipped", OK, only_if: output("check", "go"))
            .step("ran", OK, only_if: output("check", "yes")),
  # endregion wf-only-if
  # region wf-child
  wf("parent").step("pre", PRE).child("kid", "conf-steps-#{LANG}", input: { x: output("pre", "x") }),
  # endregion wf-child
  # region wf-continue-as-new
  wf("loop").step("count", COUNT, input: { n: input("n") })
            .continue_as_new(input: { n: output("count", "n") }, only_if: output("count", "more")),
  # endregion wf-continue-as-new
  # region wf-wait-compensation
  wf("waitsaga").timer("hold", for_ms: 300, compensate: compensation(RELEASE_HOLD, input: output("hold")))
                .step("charge", CHARGE),
  # endregion wf-wait-compensation
  # region wf-scope
  wf("scoped").scope("optional") { step("long", LONG_STEP, heartbeat_ms: 5000) }
              .step("after", OK),
  wf("shield").step("charge", CHARGE)
              .scope("cleanup", non_cancellable: true) { step("tidy", OK) },
  # endregion wf-scope
  # region wf-update
  wf("upd").wait_for("hold", signal: "go", timeout_ms: 60_000)
           .update("rename", RENAME, validate: update_input("name"), message: "name is required")
           .update("echo", result: { got: update_input }),
  # endregion wf-update
  # region wf-change-gate
  wf("gated").change("fmt", max: 2)
             .step("old_way", OK, gate: gate("fmt", max: 1))
             .step("new_way", OK, gate: gate("fmt", min: 2)),
  # endregion wf-change-gate
]

# What the test suite sets on its worker; the harness chooses the lease TTL (CONF_LEASE_TTL_MS).
WORKER_OPTIONS = { concurrency: 8, service_name: "conformance-#{LANG}",
                   lease_ttl_ms: ENV.fetch("CONF_LEASE_TTL_MS", "30000").to_i }.freeze

JOBS = [ContextJob, RetryJob, DeadJob, ExhaustJob, SealedJob, ProduceJob, RunatJob, ProduceRunatJob,
        OptJob, ProduceOptionsJob, SchedJob, RegisterSchedJob, RateLimitJob,
        UniqueSlowJob, ProduceUniqueJob, ReenqueueUniqueJob, BatchMemberJob, ProduceBatchJob, BatchDoneJob, SlowJob,
        WfClientJob, WfUpdateJob, MwJob, MwSkipJob].freeze

# What only the test suite needs on its worker: the two middlewares of the worker_middleware scenario.
def suite_settings(worker)
  worker.use(&M1).use(&M2) # first registered = outermost
end

# region worker
client = JoobQ::Client.new(gateway_url: ENV.fetch("JOOBQ_GATEWAY_URL"), token: ENV.fetch("JOOBQ_SDK_TOKEN"))
worker = JoobQ::Worker.new(client: client, worker_id: WORKER_ID, task_queues: [QUEUE, WF_QUEUE], **WORKER_OPTIONS)
JOBS.each { |j| worker.register_job(j) }
workflows.each { |w| worker.register_workflow(w) }
suite_settings(worker) # test suite only: its middleware
worker.start
# endregion worker
