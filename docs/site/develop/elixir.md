# Elixir

The Elixir SDK, `joobq_ex` (module `JoobQ`, source in the joobqui repository, `sdks/elixir/`), is a client of the SDK
gateway of your self-hosted JoobQUI server. It enqueues jobs, registers schedules, uses JoobQ Pro batches and rate limits,
starts and talks to workflow runs, and **runs jobs and workflow steps inside your application**, under its supervision
tree. It talks HTTPS to the gateway only: it never connects to Redis or to your database. It depends on `finch`, `jason`
and `telemetry`.

Everything on the other pages of this section applies to it with the names below. If you are choosing between this SDK and
Oban, read [JoobQ's Elixir SDK and Oban](./elixir-and-oban.md).

## Requirements and install

- Elixir 1.16 or newer (`elixir: "~> 1.16"` in the package's `mix.exs`). The conformance suite runs it on Elixir 1.17.3
  and Erlang/OTP 27.2.
- A JoobQUI server of the SDK's version or later (the SDK is 0.1.1), its origin, and its SDK token
  (`JOOBQUI_SDK_TOKEN` on the server; see [Connect](./index.md#connect)).

`joobq_ex` is **not on Hex yet**, and no package of that name on Hex comes from this project until its first release:
do not install `{:joobq_ex, "~> ..."}` from Hex before then. Take it from the joobqui repository instead, as a git
dependency on its `sdks/elixir` folder pinned to the release tag of your server (`sparse:` checks out only that folder),
or as a path dependency on a checkout.

```elixir
# mix.exs, from git, pinned to your server's release tag
{:joobq_ex, git: "https://github.com/azutoolkit/joobqui.git", sparse: "sdks/elixir", tag: "v0.1.1"}

# mix.exs, from a checkout of the repository
{:joobq_ex, path: "../joobqui/sdks/elixir"}
```

After the first Hex release the line is:

```elixir
{:joobq_ex, "~> 0.1.1"}
```

## Start an instance in your supervision tree

An instance is the Finch pool its calls go through and, when you give it `:queues`, a worker. Start it as a child of your
application's supervisor:

```elixir
children = [
  {JoobQ,
   url: "https://joobqui.example.com",
   token: System.fetch_env!("JOOBQ_SDK_TOKEN"),
   queues: ["mail"],
   workers: [MyApp.Welcome],
   middleware: [MyApp.Timing]}
]
```

| Option | What it does |
|---|---|
| `:url`, `:token` | The server's origin and its SDK token (required). `http://` is refused unless the host is loopback, or `allow_insecure: true` (development only). |
| `:queues`, `:workers` | The queues the worker takes jobs from, and the modules that `use JoobQ.Worker`. Without `:queues` the instance only produces. A job of a type no listed module handles goes to the dead letter queue. |
| `:workflows` | The workflows whose steps the worker runs; each one's task queue joins `:queues`, and its blueprint is registered when the worker starts. |
| `:middleware` | `JoobQ.Middleware` modules (or `{module, opts}`) around every run, the first listed outermost. |
| `:worker_id`, `:service`, `:team` | What the **Workers** page shows. |
| `:concurrency` | Jobs run at once, 1 to 1000 (4 by default). |
| `:lease_ttl_ms`, `:drain_timeout` | A lease's lifetime (30 s by default) and how long a stopping worker has to finish what it holds (30 s by default). |
| `:request_timeout`, `:pool_size`, `:name` | Per-call timeout (60 s), kept-alive connections (50), and the instance's name for a second instance. |

When the application stops (SIGTERM included, or `Supervisor.stop/1`) the worker stops polling, runs what it holds, sends
the outcomes and deregisters. A stop can take up to 52 seconds with the defaults, which is longer than Kubernetes' default
termination grace period of 30 seconds: set `terminationGracePeriodSeconds` to 60, or lower `:drain_timeout` (with 8 000 ms
and the default lease, a stop takes at most 30 s). A job not settled by then is left to its lease: the gateway queues it
again when the lease expires, with one retry used. How a worker runs is described on [SDKs: install and connect](./index.md#how-a-worker-runs).

## Jobs

A job is a module that does `use JoobQ.Worker` and implements `perform/1`. It answers `:ok`, `{:ok, output}` (JSON) or
`{:error, reason}`; a raise, an exit or a throw fails the run, and the job is retried while it has retries left.
`JoobQ.NonRetryable`, raised or returned, sends it to the [dead letter queue](./dead-letters.md) at once.

```elixir
defmodule MyApp.Welcome do
  use JoobQ.Worker, queue: "mail", max_retries: 5

  @impl JoobQ.Worker
  def perform(%JoobQ.Job{payload: %{"to" => to}, context: context}) do
    MyApp.Mailer.welcome(to, context["tenant_id"])
  end
end

MyApp.Welcome.enqueue(%{to: "a@example.com"}, context: %{tenant_id: "t1"})
```

`:job_type` is the module's name unless you give one; a producer in another language enqueues the job by that name. A
handler reads the producer's request context from `job.context`; inside `perform/1`, what it enqueues, batches or starts
carries that context under its own (see [Middleware and request context](./middleware.md)). A process the handler spawns
does not.

To enqueue from anywhere, with the options of [Jobs](./jobs.md):

```elixir
{:ok, %{"jid" => jid}} =
  JoobQ.enqueue("mail", "MyApp.Welcome", %{to: "a@example.com"},
    delay_ms: 60_000, unique_key: "welcome-42", encrypt_fields: [:to])
```

`JoobQ.enqueue_async/4` returns a `Task`; `JoobQ.enqueue_many/2` sends up to 500 jobs a call (see
[Batch enqueue and batches](./batches.md)); `enqueue!/4` and `enqueue_many!/2` raise the error instead of answering it. The
other calls answer `{:ok, answer}` or `{:error, %JoobQ.Error{}}`.

A producer call is sent once and never retried. An error with reason `:transport` or `:bad_response` may mean the job was
stored, so give a job a `unique_key` ([Unique jobs](./unique-jobs.md)) to make sending it again safe.

## Schedules

```elixir
JoobQ.register_schedule("nightly", "mail", "digest", cron: "0 3 * * *")
```

A schedule is idempotent by its name: registering it again updates it. It fires on the server; editing, pausing and
deleting are done in the console (see [Schedules](./schedules.md)). `:every` takes `"30 seconds"`, `"5 minutes"`, and so on.

## Batches and rate limits (JoobQ Pro)

Both need a JoobQ Pro key and answer `{:error, %JoobQ.Error{reason: :pro_required}}` without one.

```elixir
{:ok, %{"batch_id" => id}} =
  JoobQ.create_batch(
    [{"mail", "MyApp.Welcome", %{to: "a@example.com"}}, {"mail", "MyApp.Welcome", %{to: "b@example.com"}}],
    on_complete: {"mail", "report"},
    context: %{"tenant" => "t1"}
  )

{:ok, progress} = JoobQ.get_batch(id)

{:ok, %{"allowed" => allowed}} = JoobQ.rate_limit("tenant-1", 10, 60_000)
```

A batch holds 1 to 1000 jobs; the gateway enqueues its callbacks (`:on_failure`, `:on_complete`, `:on_success`) exactly
once, and the SDK never does ([Batch enqueue and batches](./batches.md)). `rate_limit/3` reserves one of 10 slots a minute
for a key and never waits: `"allowed" => false` comes with `"retry_after_ms"` ([Rate limiting](./rate-limiting.md)).

## Workflows (JoobQ Pro)

The joobq-pro engine conducts every run of a registered blueprint: it retries, waits, compensates and keeps the run's
state. Your worker only runs the steps. `JoobQ.Workflow` builds a workflow and `JoobQ.Workflows` starts runs and talks to
them (see [Durable workflows](./workflows/index.md)).

```elixir
import JoobQ.Workflow

checkout =
  new("checkout", task_queue: "workflows")
  |> step("reserve", &Shop.reserve/2,
    input: %{sku: input("sku")},
    retry: retry(attempts: 3, non_retryable: [Shop.OutOfStock]),
    compensate: compensation(&Shop.release/2))
  |> parallel(fn wf -> wf |> step("charge", &Shop.charge/2) |> step("receipt", &Shop.receipt/2, after: ["charge"]) end)
  |> wait_for("approval", signal: "approve", timeout_ms: 60_000)
  |> query("total", output("charge", "amount"))

children = [{JoobQ, url: url, token: token, workflows: [checkout]}]
```

- **Steps are jobs.** A handler is `fn input, job -> ... end` (or `&Mod.fun/2`) and answers what `perform/1` answers. It
  runs once per attempt inside the instance's middleware, with the job's context. Its input is the `input:` spec with each
  reference (`input/1`, `output/2`, `ref/1`) replaced by the value it names.
- **The worker sets no timer of its own.** The engine enforces `timeout_ms` and `heartbeat_ms`; call
  `JoobQ.Job.heartbeat/1` in a long step more often than that.
- **Registration.** When the worker starts, before it registers itself, it sends each blueprint. A refused one (4xx) is
  logged with the gateway's code and message and not sent again; one that met a 5xx is sent again with the next
  registration.
- **Building raises** `ArgumentError` naming the workflow, the node and the option, never a value. A step may only read
  steps declared before it. `:workflows` takes `%JoobQ.Workflow{}` values, not modules.
- **Not retried:** a raised exception whose module is listed in the step's `non_retryable:`, and `JoobQ.NonRetryable`.

From a producer: `JoobQ.start_workflow(name, input, id: "order-1")`, `signal_workflow/4`, `update_workflow/4`,
`query_workflow/3`, `upsert_workflow_attributes/2`, and the reads `describe_workflow/2`, `workflow_result/2` and
`workflow_history/2`. Each is sent once. A run id is one percent-encoded path segment and stays out of telemetry.

## Telemetry

The SDK emits `:telemetry` spans (`:start`, then `:stop` or `:exception`, with `duration` in native units):

| Event | Metadata |
|---|---|
| `[:joobq, :enqueue, *]` | `instance`, `queue`, `job_type` |
| `[:joobq, :schedule, *]` | `instance`, `schedule`, `queue`, `job_type` |
| `[:joobq, :rate_limit, *]` | `instance`, `limit`, `period_ms` (never the key) |
| `[:joobq, :batch, *]` | `instance`, `size` |
| `[:joobq, :job, *]` | `instance`, `queue`, `job_type`, `jid`, `attempt`, `task_kind` |
| `[:joobq, :workflow, *]` | `instance`, `call`, `name` |
| `[:joobq, :blueprint, *]` | `instance`, `workflow` |
| `[:joobq, :request, *]` | `name`, `method`, `path` |

The `:stop` event adds the outcome (`result`, `status`, `reason`, and for a job `outcome`, `retryable`, `error_class`). A
workflow step's job span is a job's, with `task_kind` `"activity"`, `"compensation"` or `"update"`. None of JoobQ's own
events carries a payload, an output, a lease token or the SDK token. Finch emits its own `[:finch, ...]` events whose
metadata carries the request, headers included: do not attach a handler to them that logs it, or the token is logged.

## Security notes

- A worker keeps its lease tokens in a public named ETS table that any process in the VM can read.
  `inspect/1` of a `JoobQ.Job` leaves out its lease token, payload and context, but `inspect(job, structs: false)` and
  Erlang's `~p` print them: do not log a job that way.
- A failed job sends its error's class, a cleaned message (valid UTF-8, no control characters, at most 4 000 code points)
  and up to 50 stack frames, never their arguments. A message you raise yourself is sent as it is: keep secrets out of it.

## Where it is tested

The SDK passes the same conformance scenarios as the other languages, against a real server, and the Quickstart's
[first worker](../quickstart.md) has an Elixir tab. The feature matrix shows what each language covers:
[Feature matrix](../reference/feature-matrix.md).
