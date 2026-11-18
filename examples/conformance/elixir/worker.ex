# Elixir conformance worker (script/sdk-conformance, templates/sdks/CONTRACT.md).
# region sdk-install
# mix.exs: {:joobq_ex, path: "../../../sdks/elixir"}
# endregion sdk-install

defmodule Conformance do
  @moduledoc false
  # The harness's names for this run, read when the worker starts.

  def lang, do: System.fetch_env!("CONF_LANG")
  def queue, do: System.fetch_env!("CONF_QUEUE")
  def wf_queue, do: System.fetch_env!("CONF_WF_QUEUE")
  def results, do: System.fetch_env!("CONF_RESULTS_QUEUE")
  def now_ms, do: System.system_time(:millisecond)

  # What a handler saw, as a job on the sink queue the harness reads; it carries the running job's context.
  def report(scenario, payload, values \\ %{}) do
    base = %{scenario: scenario, probe: payload["probe"], now_ms: now_ms()}
    {:ok, _job} = JoobQ.enqueue(results(), "conf.result", Map.merge(base, values))
    :ok
  end

  def enqueue(job_type, payload, opts \\ []), do: JoobQ.enqueue(queue(), job_type, payload, opts)
end

# worker_middleware: task id -> what ran, in order. Module state, as an application keeps its own.
defmodule Conformance.Traces do
  @moduledoc false
  def new, do: :ets.new(__MODULE__, [:named_table, :public, :bag])
  def add(task_id, mark), do: :ets.insert(__MODULE__, {task_id, System.unique_integer([:monotonic]), mark})

  def of(task_id),
    do: __MODULE__ |> :ets.lookup(task_id) |> Enum.sort_by(&elem(&1, 1)) |> Enum.map(&elem(&1, 2))
end

# region job-define
defmodule Conformance.ContextJob do
  use JoobQ.Worker, queue: "conf", job_type: "conf.context"

  @impl JoobQ.Worker
  def perform(job) do
    Conformance.report("context", job.payload, %{tenant: job.context["tenant_id"], x: job.payload["x"]})
  end
end

# endregion job-define

# region job-retry
defmodule Conformance.RetryJob do
  use JoobQ.Worker, queue: "conf", job_type: "conf.retry", max_retries: 3

  @impl JoobQ.Worker
  def perform(%JoobQ.Job{attempt: attempt}) when attempt < 3, do: raise("transient failure on attempt #{attempt}")
  def perform(job), do: Conformance.report("retry", job.payload, %{attempt: job.attempt})
end

defmodule Conformance.DeadJob do
  use JoobQ.Worker, queue: "conf", job_type: "conf.dead"

  @impl JoobQ.Worker
  def perform(job) do
    Conformance.report("dead_attempt", job.payload)
    raise JoobQ.NonRetryable, "permanent failure #{job.payload["probe"]}"
  end
end

# endregion job-retry

defmodule Conformance.ExhaustJob do
  use JoobQ.Worker, queue: "conf", job_type: "conf.exhaust", max_retries: 1

  @impl JoobQ.Worker
  def perform(job), do: raise("always failing #{job.payload["probe"]}")
end

# region job-sealed
defmodule Conformance.SealedJob do
  use JoobQ.Worker, queue: "conf", job_type: "conf.sealed"

  # The gateway opened the sealed card_number before the worker got the job.
  @impl JoobQ.Worker
  def perform(%JoobQ.Job{payload: payload}) do
    sha = :sha256 |> :crypto.hash(payload["card_number"]) |> Base.encode16(case: :lower)
    Conformance.report("sealed", payload, %{card_sha256: sha, enqueued_before_ms: payload["enqueued_before_ms"]})
  end
end

# endregion job-sealed

# region job-delay
defmodule Conformance.ProduceJob do
  use JoobQ.Worker, queue: "conf", job_type: "conf.produce"

  @impl JoobQ.Worker
  def perform(%JoobQ.Job{payload: p}) do
    # Before the call: the gateway counts the delay from when it receives it.
    before = Conformance.now_ms()
    sealed = %{probe: p["probe"], card_number: p["card_number"], enqueued_before_ms: before}

    {:ok, %{"jid" => jid}} =
      Conformance.enqueue("conf.sealed", sealed, delay_ms: 1_500, encrypt_fields: ["card_number"])

    Conformance.report("produce", p, %{jid: jid})
  end
end

# endregion job-delay

defmodule Conformance.RunatJob do
  use JoobQ.Worker, queue: "conf", job_type: "conf.runat"

  @impl JoobQ.Worker
  def perform(job),
    do: Conformance.report("runat", job.payload, %{enqueued_before_ms: job.payload["enqueued_before_ms"]})
end

# region job-run-at
defmodule Conformance.ProduceRunatJob do
  use JoobQ.Worker, queue: "conf", job_type: "conf.produce_runat"

  @impl JoobQ.Worker
  def perform(%JoobQ.Job{payload: p}) do
    # Before the call: the gateway schedules the job to run at run_at_ms.
    before = Conformance.now_ms()
    payload = %{probe: p["probe"], enqueued_before_ms: before}
    {:ok, %{"jid" => jid}} = Conformance.enqueue("conf.runat", payload, run_at_ms: before + 1_500)
    Conformance.report("produce_runat", p, %{jid: jid})
  end
end

# endregion job-run-at

defmodule Conformance.OptJob do
  use JoobQ.Worker, queue: "conf", job_type: "conf.opt"

  @impl JoobQ.Worker
  def perform(job), do: Conformance.report("opt", job.payload, %{tag: job.payload["tag"]})
end

# region job-options
defmodule Conformance.ProduceOptionsJob do
  use JoobQ.Worker, queue: "conf", job_type: "conf.produce_options"

  @impl JoobQ.Worker
  def perform(%JoobQ.Job{payload: p}) do
    key = "optkey-#{p["probe"]}"
    first = [expires_ms: 3_600_000, timeout_ms: 60_000, unique_key: key, unique_ttl_ms: 60_000]
    {:ok, _first} = Conformance.enqueue("conf.opt", %{probe: p["probe"], tag: "first"}, first)

    {:ok, _second} =
      Conformance.enqueue("conf.opt", %{probe: p["probe"], tag: "second"}, unique_key: key, unique_ttl_ms: 60_000)

    Conformance.report("produce_options", p)
  end
end

# endregion job-options

defmodule Conformance.SchedJob do
  use JoobQ.Worker, queue: "conf", job_type: "conf.sched"

  @impl JoobQ.Worker
  def perform(job), do: Conformance.report("sched", job.payload)
end

# region schedule
defmodule Conformance.RegisterSchedJob do
  use JoobQ.Worker, queue: "conf", job_type: "conf.register_sched"

  @impl JoobQ.Worker
  def perform(%JoobQ.Job{payload: p}) do
    name = "conf-sched-#{Conformance.lang()}-#{p["probe"]}"
    opts = [every: "3 seconds", payload: %{probe: p["probe"]}]
    {:ok, %{"id" => id}} = JoobQ.register_schedule(name, Conformance.queue(), "conf.sched", opts)
    Conformance.report("register_sched", p, %{id: id})
  end
end

# endregion schedule

# region rate-limit
defmodule Conformance.RateLimitJob do
  use JoobQ.Worker, queue: "conf", job_type: "conf.ratelimit"

  @impl JoobQ.Worker
  def perform(%JoobQ.Job{payload: p}) do
    key = "rl-#{p["probe"]}"
    [r1, r2, r3] = for _ <- 1..3, do: elem(JoobQ.rate_limit(key, 2, 60_000), 1)

    Conformance.report("ratelimit", p, %{
      allowed1: r1["allowed"],
      allowed2: r2["allowed"],
      allowed3: r3["allowed"],
      retry3: r3["retry_after_ms"]
    })
  end
end

# endregion rate-limit

defmodule Conformance.BatchMemberJob do
  use JoobQ.Worker, queue: "conf", job_type: "conf.batchmember"

  @impl JoobQ.Worker
  def perform(%JoobQ.Job{payload: %{"fail" => true}}), do: raise("batch member failed on purpose")
  def perform(job), do: {:ok, %{n: job.payload["n"]}}
end

# region batch
defmodule Conformance.ProduceBatchJob do
  use JoobQ.Worker, queue: "conf", job_type: "conf.produce_batch"

  @impl JoobQ.Worker
  def perform(%JoobQ.Job{payload: p}) do
    queue = Conformance.queue()
    members = for n <- 1..3, do: {queue, "conf.batchmember", %{probe: p["probe"], n: n, fail: n == 3}, max_retries: 0}
    done = {queue, "conf.batchdone", %{probe: p["probe"]}}
    opts = [on_complete: done, on_failure: done, description: "conformance #{p["probe"]}"]
    {:ok, batch} = JoobQ.create_batch(members, opts)
    Conformance.report("produce_batch", p, %{batch_id: batch["batch_id"], total: batch["total"]})
  end
end

defmodule Conformance.BatchDoneJob do
  use JoobQ.Worker, queue: "conf", job_type: "conf.batchdone"

  # The gateway's callback: its payload carries the batch, %{"id", "kind", "total", "succeeded", "failed"}.
  @impl JoobQ.Worker
  def perform(%JoobQ.Job{payload: %{"batch" => batch} = p}) do
    {:ok, %{"status" => status}} = JoobQ.get_batch(batch["id"])
    counts = Map.take(batch, ["kind", "total", "succeeded", "failed"])
    Conformance.report("batchdone", p, Map.put(counts, "status", status))
  end
end

# endregion batch

# region client-reads
defmodule Conformance.WfClientJob do
  use JoobQ.Worker, queue: "conf", job_type: "conf.wfclient"

  @impl JoobQ.Worker
  def perform(%JoobQ.Job{payload: %{"wf_id" => wf} = p}) do
    {:ok, doubled} = JoobQ.query_workflow(wf, "doubled")
    {:ok, run} = JoobQ.describe_workflow(wf)
    {:ok, events} = JoobQ.workflow_history(wf)
    {:ok, changed} = JoobQ.upsert_workflow_attributes(wf, set: %{"conf_tag" => p["probe"]})
    {:ok, _signalled} = JoobQ.signal_workflow(wf, "release", %{by: p["probe"]})
    {:ok, result} = JoobQ.workflow_result(wf, wait_ms: 20_000)

    Conformance.report("wfclient", p, %{
      doubled: doubled,
      status: run["status"],
      closed: run["closed"],
      events: length(events),
      tag: (changed["attributes"] || %{})["conf_tag"],
      result_status: result["status"],
      result_closed: result["closed"]
    })
  end
end

# endregion client-reads

# region wf-update-client
defmodule Conformance.WfUpdateJob do
  use JoobQ.Worker, queue: "conf", job_type: "conf.wfupdate"

  @impl JoobQ.Worker
  def perform(%JoobQ.Job{payload: p}) do
    {:ok, outcome} = JoobQ.update_workflow(p["wf_id"], "echo", %{v: p["probe"]}, wait_ms: 10_000)
    Conformance.report("wfupdate", p, %{status: outcome["status"], got: (outcome["result"] || %{})["got"]})
  end
end

# endregion wf-update-client

defmodule Conformance.UniqueSlowJob do
  use JoobQ.Worker, queue: "conf", job_type: "conf.uniqueslow"

  @impl JoobQ.Worker
  def perform(job) do
    Process.sleep(2_000)
    Conformance.report("uniqueslow", job.payload, %{n: job.payload["n"]})
  end
end

# region job-unique-mode
defmodule Conformance.ProduceUniqueJob do
  use JoobQ.Worker, queue: "conf", job_type: "conf.produce_unique"

  @impl JoobQ.Worker
  def perform(%JoobQ.Job{payload: p}) do
    opts = [unique_key: "um-#{p["probe"]}", unique_mode: :until_executed]
    {:ok, _first} = Conformance.enqueue("conf.uniqueslow", %{probe: p["probe"], n: 1}, opts)
    {:ok, _second} = Conformance.enqueue("conf.uniqueslow", %{probe: p["probe"], n: 2}, opts)
    Conformance.report("produce_unique", p)
  end
end

# endregion job-unique-mode

defmodule Conformance.ReenqueueUniqueJob do
  use JoobQ.Worker, queue: "conf", job_type: "conf.reenqueue_unique"

  @impl JoobQ.Worker
  def perform(%JoobQ.Job{payload: p}) do
    opts = [unique_key: "um-#{p["probe"]}", unique_mode: :until_executed]
    {:ok, _third} = Conformance.enqueue("conf.uniqueslow", %{probe: p["probe"], n: 3}, opts)
    Conformance.report("reenqueue_unique", p)
  end
end

defmodule Conformance.SlowJob do
  use JoobQ.Worker, queue: "conf", job_type: "conf.slow"

  @impl JoobQ.Worker
  def perform(job) do
    Process.sleep(job.payload["ms"] || 2_500)
    Conformance.report("slow", job.payload)
  end
end

# region middleware
# Outer middleware: runs first, reports what ran inside it and the output it got back.
defmodule Conformance.M1 do
  @behaviour JoobQ.Middleware

  @impl JoobQ.Middleware
  def call(%JoobQ.Job{type: type} = job, next, _opts) when type in ["conf.mw", "conf.mw_skip"] do
    Conformance.Traces.add(job.jid, "m1")
    returned = next.()
    output = with {:ok, output} <- returned, do: output
    Conformance.report("mw", job.payload, %{trace: Conformance.Traces.of(job.jid), output: output})
    returned
  end

  def call(_job, next, _opts), do: next.()
end

# Inner middleware: wraps conf.mw's output; short-circuits conf.mw_skip without calling next.
defmodule Conformance.M2 do
  @behaviour JoobQ.Middleware

  @impl JoobQ.Middleware
  def call(%JoobQ.Job{type: "conf.mw_skip"} = job, _next, _opts) do
    Conformance.Traces.add(job.jid, "m2")
    {:ok, %{skipped: true}}
  end

  def call(%JoobQ.Job{type: "conf.mw"} = job, next, _opts) do
    Conformance.Traces.add(job.jid, "m2")
    with {:ok, output} <- next.(), do: {:ok, %{wrapped: output}}
  end

  def call(_job, next, _opts), do: next.()
end

# endregion middleware

defmodule Conformance.MwJob do
  use JoobQ.Worker, queue: "conf", job_type: "conf.mw"

  @impl JoobQ.Worker
  def perform(job) do
    Conformance.Traces.add(job.jid, "handler")
    {:ok, %{x: 1}}
  end
end

defmodule Conformance.MwSkipJob do
  use JoobQ.Worker, queue: "conf", job_type: "conf.mw_skip"

  # Must never run: M2 does not call next.
  @impl JoobQ.Worker
  def perform(job) do
    Conformance.report("mw_skip_ran", job.payload)
    {:ok, %{ran: true}}
  end
end

# region wf-non-retryable-error
# A failure the `nonretry` workflow lists as non-retryable: a top-level module, so its name (the error class the
# worker reports and the engine matches) is exactly "CardDeclined".
defmodule CardDeclined do
  defexception message: "card declined"
end

# endregion wf-non-retryable-error

# The step handlers the workflows below share: `fn input, job -> ... end`, answering as perform/1 does.
defmodule Conformance.Steps do
  @moduledoc false

  def ok(_input, _job), do: {:ok, %{ok: true}}

  def branch(_input, _job), do: timed(1_500)
  def timed(_input, _job), do: timed(300)

  defp timed(ms) do
    start = Conformance.now_ms()
    Process.sleep(ms)
    {:ok, %{start_ms: start, end_ms: Conformance.now_ms()}}
  end

  # region wf-heartbeat-activity
  # Attempt 1 never beats and is timed out by heartbeat_ms; attempt 2 beats and finishes.
  def beating(_input, %JoobQ.Job{attempt: 1}) do
    Process.sleep(6_000)
    {:ok, %{attempt: 1}}
  end

  def beating(_input, job) do
    for _ <- 1..10 do
      JoobQ.Job.heartbeat(job)
      Process.sleep(200)
    end

    {:ok, %{attempt: job.attempt}}
  end

  # endregion wf-heartbeat-activity

  # The `saga` and `waitsaga` workflows' failing step: a non-retryable error, so compensation runs at once.
  def charge(_input, _job), do: raise(JoobQ.NonRetryable, "card declined")
  def check(_input, _job), do: {:ok, %{go: false, yes: true}}
  def pre(_input, _job), do: {:ok, %{x: 5}}

  def count(%{n: n}, _job), do: {:ok, %{n: n + 1, more: n + 1 < 3}}
  def release_hold(input, _job), do: {:ok, %{released_hold: input}}

  # region wf-scope-activity
  # Runs until its scope is cancelled: JoobQ.Job.heartbeat/1 answers true once a cancel was asked for.
  def long_step(_input, job) do
    Enum.reduce_while(1..150, {:ok, %{stopped: false}}, fn _, stopped ->
      if JoobQ.Job.heartbeat(job) do
        {:halt, {:ok, %{stopped: true}}}
      else
        Process.sleep(200)
        {:cont, stopped}
      end
    end)
  end

  # endregion wf-scope-activity

  # region wf-update-handler
  # An update handler gets the update's input as the engine resolved it.
  def rename(input, _job), do: {:ok, %{renamed: input["name"]}}
  # endregion wf-update-handler
end

defmodule Conformance.Workflows do
  @moduledoc false
  import JoobQ.Workflow

  alias Conformance.Steps

  defp wf(kind, opts \\ []),
    do: new("conf-#{kind}-#{Conformance.lang()}", [task_queue: Conformance.wf_queue()] ++ opts)

  # region wf-steps
  def steps do
    wf("steps")
    |> step("a", fn input, job -> {:ok, %{doubled: input.x * 2, tenant: job.context["tenant_id"]}} end,
      input: %{x: input("x")}
    )
    |> step("b", fn input, _job -> {:ok, %{plus_one: input.v + 1}} end, input: %{v: output("a", "doubled")})
  end

  # endregion wf-steps

  # region wf-retry
  def retries do
    # The engine retries the step: its attempt number counts the calls.
    flaky = fn
      _input, %JoobQ.Job{attempt: calls} when calls < 3 -> raise "flaky call #{calls}"
      _input, job -> {:ok, %{calls: job.attempt}}
    end

    wf("retry") |> step("flaky", flaky, retry: retry(attempts: 3, initial_ms: 100))
  end

  # endregion wf-retry

  # region wf-saga
  def saga do
    release = compensation(fn input, _job -> {:ok, %{released: input}} end, input: output("reserve", "reservation"))

    wf("saga")
    |> step("reserve", fn input, _job -> {:ok, %{reservation: "res-#{input.probe}"}} end,
      input: %{probe: input("probe")},
      compensate: release
    )
    |> step("charge", &Steps.charge/2)
  end

  # endregion wf-saga

  # region wf-parallel
  def parallel do
    join = fn input, _job -> {:ok, %{sum: input.a + input.b}} end

    wf("parallel")
    |> parallel(fn wf ->
      wf |> step("p1", fn _i, _j -> {:ok, %{v: 1}} end) |> step("p2", fn _i, _j -> {:ok, %{v: 2}} end)
    end)
    |> step("join", join, input: %{a: output("p1", "v"), b: output("p2", "v")})
  end

  # endregion wf-parallel

  # region wf-signal
  def signal do
    wf("signal")
    |> step("before", &Steps.ok/2)
    |> wait_for("approval", signal: "approve", timeout_ms: 60_000)
    |> step("after", fn input, _job -> {:ok, %{approved_by: input.by}} end, input: %{by: output("approval", "by")})
  end

  # endregion wf-signal

  # region wf-timer
  def timer do
    wf("timer")
    |> timer("pause", for_ms: 3_000)
    |> step("after", fn _input, _job -> {:ok, %{now_ms: Conformance.now_ms()}} end)
  end

  # endregion wf-timer

  def resume do
    slow = fn
      _input, %JoobQ.Job{attempt: 1} ->
        Process.sleep(60_000)
        {:ok, %{attempt: 1}}

      _input, job ->
        {:ok, %{attempt: job.attempt}}
    end

    wf("resume")
    |> step("first", fn _input, job -> {:ok, %{attempt: job.attempt, pid: System.pid()}} end)
    |> step("slow", slow, retry: retry(attempts: 3, initial_ms: 100))
  end

  def overlap,
    do: wf("overlap") |> parallel(fn wf -> wf |> step("s1", &Steps.branch/2) |> step("s2", &Steps.branch/2) end)

  # region wf-query
  def query do
    wf("query")
    |> step("a", fn input, _job -> {:ok, %{doubled: input.x * 2}} end, input: %{x: input("x")})
    |> wait_for("hold", signal: "release", timeout_ms: 60_000)
    |> step("b", &Steps.ok/2)
    |> query("doubled", output("a", "doubled"))
    |> query("who", input("who"))
    |> query("released_by", output("hold", "by"))
  end

  # endregion wf-query

  def blueprint do
    wf("blueprint")
    |> step("first", &Steps.ok/2, retry: retry(attempts: 2, initial_ms: 100))
    |> parallel(fn wf -> wf |> step("left", &Steps.ok/2) |> step("right", &Steps.ok/2) end)
    |> wait_for("gate", signal: "go", timeout_ms: 60_000)
    |> step("last", &Steps.ok/2)
  end

  # region wf-after
  def after_flow,
    do:
      wf("after")
      |> parallel(fn wf -> wf |> step("a1", &Steps.timed/2) |> step("a2", &Steps.timed/2, after: ["a1"]) end)

  # endregion wf-after

  # region wf-non-retryable
  def nonretry do
    decline = fn _input, _job -> raise CardDeclined end
    wf("nonretry") |> step("decline", decline, retry: retry(attempts: 5, initial_ms: 10, non_retryable: [CardDeclined]))
  end

  # endregion wf-non-retryable

  # region wf-heartbeat
  def heartbeat,
    do:
      wf("heartbeat") |> step("beat", &Steps.beating/2, heartbeat_ms: 2_500, retry: retry(attempts: 2, initial_ms: 10))

  # endregion wf-heartbeat

  # region wf-timeout
  def deadline do
    slow = fn _input, _job ->
      Process.sleep(4_000)
      {:ok, %{ok: true}}
    end

    wf("deadline", timeout_ms: 1_500) |> step("slow", slow)
  end

  # endregion wf-timeout

  # region wf-only-if
  def cond do
    wf("cond")
    |> step("check", &Steps.check/2)
    |> step("skipped", &Steps.ok/2, only_if: output("check", "go"))
    |> step("ran", &Steps.ok/2, only_if: output("check", "yes"))
  end

  # endregion wf-only-if

  # region wf-child
  def parent do
    wf("parent")
    |> step("pre", &Steps.pre/2)
    |> child("kid", "conf-steps-#{Conformance.lang()}", input: %{x: output("pre", "x")})
  end

  # endregion wf-child

  # region wf-continue-as-new
  def loop do
    wf("loop")
    |> step("count", &Steps.count/2, input: %{n: input("n")})
    |> continue_as_new(input: %{n: output("count", "n")}, only_if: output("count", "more"))
  end

  # endregion wf-continue-as-new

  # region wf-wait-compensation
  def waitsaga do
    wf("waitsaga")
    |> timer("hold", for_ms: 300, compensate: compensation(&Steps.release_hold/2, input: output("hold")))
    |> step("charge", &Steps.charge/2)
  end

  # endregion wf-wait-compensation

  # region wf-scope
  def scoped do
    wf("scoped")
    |> scope("optional", fn wf -> step(wf, "long", &Steps.long_step/2, heartbeat_ms: 5_000) end)
    |> step("after", &Steps.ok/2)
  end

  def shield do
    wf("shield")
    |> step("charge", &Steps.charge/2)
    |> scope("cleanup", [non_cancellable: true], fn wf -> step(wf, "tidy", &Steps.ok/2) end)
  end

  # endregion wf-scope

  # region wf-update
  def upd do
    wf("upd")
    |> wait_for("hold", signal: "go", timeout_ms: 60_000)
    |> update("rename", &Steps.rename/2, validate: update_input("name"), message: "name is required")
    |> update("echo", result: %{got: update_input()})
  end

  # endregion wf-update

  # region wf-change-gate
  def gated do
    wf("gated")
    |> change("fmt", max: 2)
    |> step("old_way", &Steps.ok/2, gate: gate("fmt", max: 1))
    |> step("new_way", &Steps.ok/2, gate: gate("fmt", min: 2))
  end

  # endregion wf-change-gate

  @doc "Every workflow of the suite."
  def all do
    [steps(), retries(), saga(), parallel(), signal(), timer(), resume(), overlap(), query(), blueprint()] ++
      [after_flow(), nonretry(), heartbeat(), deadline(), cond(), parent(), loop(), waitsaga(), scoped(), shield()] ++
      [upd(), gated()]
  end
end

defmodule Conformance.Application do
  @moduledoc false
  use Application

  alias Conformance.{M1, M2}

  @jobs [
    Conformance.ContextJob,
    Conformance.RetryJob,
    Conformance.DeadJob,
    Conformance.ExhaustJob,
    Conformance.SealedJob,
    Conformance.ProduceJob,
    Conformance.RunatJob,
    Conformance.ProduceRunatJob,
    Conformance.OptJob,
    Conformance.ProduceOptionsJob,
    Conformance.SchedJob,
    Conformance.RegisterSchedJob,
    Conformance.RateLimitJob,
    Conformance.UniqueSlowJob,
    Conformance.ProduceUniqueJob,
    Conformance.ReenqueueUniqueJob,
    Conformance.BatchMemberJob,
    Conformance.ProduceBatchJob,
    Conformance.BatchDoneJob,
    Conformance.SlowJob,
    Conformance.WfClientJob,
    Conformance.WfUpdateJob,
    Conformance.MwJob,
    Conformance.MwSkipJob
  ]

  @impl Application
  def start(_type, _args) do
    Conformance.Traces.new()

    with {:ok, _pid} = started <- tree() do
      Conformance.RefusalWatch.start(JoobQ)
      started
    end
  end

  defp tree do
    # region worker
    worker = [
      url: System.fetch_env!("JOOBQ_GATEWAY_URL"),
      token: System.fetch_env!("JOOBQ_SDK_TOKEN"),
      worker_id: System.fetch_env!("CONF_WORKER_ID"),
      queues: [Conformance.queue(), Conformance.wf_queue()],
      workers: @jobs,
      workflows: Conformance.Workflows.all(),
      # What the test suite sets on its worker; the harness chooses the lease TTL (CONF_LEASE_TTL_MS).
      concurrency: 8,
      service: "conformance-#{Conformance.lang()}",
      lease_ttl_ms: String.to_integer(System.get_env("CONF_LEASE_TTL_MS", "30000")),
      # Test suite only: the two middlewares of worker_middleware, the first listed outermost.
      middleware: [M1, M2]
    ]

    Supervisor.start_link([{JoobQ, worker}], strategy: :one_for_one, name: Conformance.Supervisor)
    # endregion worker
  end
end

# The instance is a transient child: a gateway that refuses this SDK (426) stops it for good, and the rest of the
# application would idle. This ends the process non-zero instead (the sdk_too_old scenario).
defmodule Conformance.RefusalWatch do
  @moduledoc false

  def start(name), do: spawn(fn -> watch(name) end)

  defp watch(name) do
    case Process.whereis(name) do
      nil ->
        gone_or_wait(name)

      instance ->
        ref = Process.monitor(instance)

        receive do
          {:DOWN, ^ref, :process, _pid, {:shutdown, %JoobQ.SdkTooOldError{} = error}} ->
            halt("the gateway refused this SDK: " <> Exception.message(error))

          # Stopped before the monitor was set: the reason is lost.
          {:DOWN, ^ref, :process, _pid, :noproc} ->
            gone_or_wait(name)

          # A crash (the supervisor restarts it) or a normal stop.
          {:DOWN, ^ref, :process, _pid, _reason} ->
            watch(name)
        end
    end
  end

  # Not running: stopped for good when the supervisor no longer has it (it stopped before the monitor was set, which
  # only a refusal does), else being restarted. The supervisor itself gone (the application stops): nothing to do.
  defp gone_or_wait(name) do
    case Supervisor.which_children(Conformance.Supervisor) |> List.keyfind(name, 0) do
      {^name, :undefined, _type, _modules} ->
        halt("the JoobQ instance stopped")

      _running ->
        Process.sleep(100)
        watch(name)
    end
  catch
    :exit, _gone -> :ok
  end

  defp halt(why) do
    IO.puts(:stderr, "conformance: " <> why)
    System.halt(1)
  end
end
