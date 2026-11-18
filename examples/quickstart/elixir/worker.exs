Mix.install([{:joobq_ex, git: "https://github.com/azutoolkit/joobqui.git", sparse: "sdks/elixir", tag: "v0.7.2"}])

defmodule WelcomeEmail do
  use JoobQ.Worker, queue: "default", job_type: "welcome.email"

  @impl JoobQ.Worker
  def perform(%JoobQ.Job{payload: %{"to" => to}}) do
    IO.puts("Welcome email sent to #{to}")
    {:ok, %{"sent_to" => to}}
  end
end

worker = [
  url: System.fetch_env!("JOOBQ_GATEWAY_URL"),
  token: System.fetch_env!("JOOBQ_SDK_TOKEN"),
  worker_id: "welcome-worker-1",
  queues: ["default"],
  workers: [WelcomeEmail]
]

{:ok, _supervisor} = Supervisor.start_link([{JoobQ, worker}], strategy: :one_for_one)
Process.sleep(:infinity)
