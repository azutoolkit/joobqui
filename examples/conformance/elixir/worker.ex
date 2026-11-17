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
