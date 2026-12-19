# Acme Commerce - Reporting Microservice (Elixir SDK)
# Demonstrates `use JoobQ.Worker` (a job), the `JoobQ.Workflow` builder (a saga whose steps this worker runs) and the
# instance a supervision tree starts (`{JoobQ, opts}`). Run it with `elixir app.exs` (script/polyglot-demo does).
Mix.install([{:joobq_ex, path: Path.expand("../../../sdks/elixir", __DIR__)}])

defmodule Acme.Reporting do
  @moduledoc false
  # The application, built once when the process boots. The worker runs inside it, so handlers call it directly; the
  # tenant a job is for comes from its request context (`job.context["tenant_id"]`).

  def render(tenant, report) do
    Process.sleep(Enum.random(15..45))
    %{"report" => report, "tenant" => tenant, "rendered_at" => DateTime.to_iso8601(DateTime.utc_now())}
  end

  def collect_ledger(period),
    do: %{ledger_id: "ledger-#{period}-#{Enum.random(1000..9999)}", rows: Enum.random(200..900)}

  def close_ledger(_period), do: %{closed: true}
  def publish(ledger_id), do: %{statement: "s3://acme-statements/#{ledger_id}.pdf"}
end

# 1. A job: a module that implements perform/1 (mirrors JoobQ::Job).
defmodule Acme.RenderReportJob do
  use JoobQ.Worker, queue: "reporting-elixir", job_type: "reports.render", max_retries: 3

  @impl JoobQ.Worker
  def perform(%JoobQ.Job{payload: payload, context: context}) do
    if payload["simulate_error"], do: raise(JoobQ.NonRetryable, "report template missing for #{payload["report"]}")

    tenant = context["tenant_id"] || "acme-global"
    {:ok, Acme.Reporting.render(tenant, payload["report"] || "daily_revenue")}
  end
end

# 2. A workflow: the JoobQ Pro engine conducts the run, this worker only runs the steps.
defmodule Acme.Workflows do
  @moduledoc false
  import JoobQ.Workflow

  def monthly_close do
    new("MonthlyCloseReportWorkflow", task_queue: "reporting-elixir")
    |> step("collect-ledger", fn input, _job -> {:ok, Acme.Reporting.collect_ledger(input.period)} end,
      input: %{period: input("period")},
      retry: retry(attempts: 3, initial_ms: 500),
      compensate: compensation(fn _input, _job -> {:ok, Acme.Reporting.close_ledger("rollback")} end)
    )
    |> step("publish-statement", fn input, _job -> {:ok, Acme.Reporting.publish(input.ledger_id)} end,
      input: %{ledger_id: output("collect-ledger", "ledger_id")}
    )
  end
end

worker = [
  url: System.get_env("JOOBQ_GATEWAY_URL", "http://127.0.0.1:8080"),
  token: System.get_env("JOOBQUI_SDK_TOKEN") || System.get_env("JOOBQ_SDK_TOKEN", "demo-polyglot-sdk-token"),
  worker_id: System.get_env("JOOBQ_WORKER_ID", "ex-reporting-#{System.pid()}"),
  concurrency: 4,
  service: "reporting-service",
  team: System.get_env("JOOBQ_TEAM", "data-platform"),
  queues: ["reporting-elixir"],
  workers: [Acme.RenderReportJob],
  workflows: [Acme.Workflows.monthly_close()]
]

# The instance registers the worker, sends the blueprint, polls and runs the jobs; it drains and deregisters when the
# VM stops (SIGTERM or SIGINT).
{:ok, _supervisor} = Supervisor.start_link([{JoobQ, worker}], strategy: :one_for_one)
IO.puts("[elixir] Starting reporting-service worker=#{worker[:worker_id]} queues=#{Enum.join(worker[:queues], ",")}")
Process.sleep(:infinity)
