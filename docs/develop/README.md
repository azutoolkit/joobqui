# SDKs: install and connect

Crystal applications use the `joobq` shard directly (`require "joobq/pro"` adds JoobQ Pro). The other nine languages use a
thin SDK, MIT, with its source in the public repository [azutoolkit/joobq-sdks](https://github.com/azutoolkit/joobq-sdks) (one folder per
language; report SDK issues there). Python, TypeScript, Ruby, Go, Rust and PHP install from
their package registries; Java and .NET are **not on Maven Central or NuGet yet**: copy the SDK from that repository
into your project. Elixir is **not on Hex yet**: take it from that repository as a git dependency pinned to your
server's release tag.

| Language | Needs | Install | Use |
|---|---|---|---|
| [Crystal](#crystal) | Crystal 1.22 or newer | `shard.yml` dependency `joobq` (MIT, public) | `require "joobq"`, and `require "joobq/pro"` for Pro |
| [Python](#python) | Python 3.9 or newer | `pip install joobq` (PyPI) | `from joobq import JoobQClient, JoobQWorker, Job` |
| [TypeScript](#typescript) | Node.js 22 or newer | `npm install joobq` (npm) | `import { JoobQClient, JoobQWorker } from 'joobq'` |
| [Ruby](#ruby) | Ruby 3.0 or newer | `gem install joobq`, or `gem "joobq"` in a Gemfile (RubyGems) | `require "joobq"` |
| [Go](#go) | Go 1.22 or newer | `go get github.com/azutoolkit/joobq-sdk-go` | `import joobq "github.com/azutoolkit/joobq-sdk-go"` |
| [Rust](#rust) | Rust, 2021 edition | `cargo add joobq` (crates.io) | `use joobq::{JoobQClient, ...}` |
| [Java](#java) | Java 17 or newer | not on Maven Central yet: copy `java/src` from joobq-sdks | compile it with your sources |
| [PHP](#php) | PHP 8.1 or newer | `composer require azutoolkit/joobq` (Packagist) | `require 'vendor/autoload.php'` |
| [.NET](#net) | .NET 8 or newer | not on NuGet yet: copy `dotnet/JoobQClient.cs` from joobq-sdks | put it in the project folder |
| [Elixir](#elixir) | Elixir 1.16 or newer | not on Hex yet: a git dependency on joobq-sdks | `{JoobQ, opts}` in your supervision tree, `use JoobQ.Worker` |

## Install, by language

Each SDK has no dependency beyond what its line names, and talks HTTPS to the server's SDK gateway only: it never
connects to Redis or to your database.

### Crystal

Crystal 1.22 or newer. Add the shard to `shard.yml` and run `shards install`. `joobq` is MIT and public, and from
JoobQ 0.9.0 it includes JoobQ Pro: there is no second shard, no private repository and no licence key.

```yaml
dependencies:
  joobq:
    github: azutoolkit/joobq
```

```crystal
require "joobq"
require "joobq/pro" # only for JoobQ Pro: workflows, batches, unique jobs, rate limits, metrics and alert rules
```

A Crystal worker runs on the shard, straight on Redis: it takes neither the gateway's address nor the SDK token.

An application still on the `joobq_pro` shard (0.8 or earlier) moves over by removing that dependency and replacing
`require "joobq_pro"` with `require "joobq/pro"`. The `JoobQPro::*` class names, the `joobq_pro:` Redis keys and the
JQ-7xx error codes are unchanged; `JOOBQ_PRO_LICENSE`, `JOOBQ_PRO_LICENSE_FILE` and `JoobQPro::LicenseError` are gone,
and the licensing error codes JQ-601 to JQ-605 are retired.

### Python

Python 3.9 or newer; standard library only.

```sh
pip install joobq
```

### TypeScript

Node.js 22 or newer; no runtime dependencies.

```sh
npm install joobq
```

### Ruby

Ruby 3.0 or newer; standard library only.

```sh
gem install joobq        # or, in a Gemfile: gem "joobq"
```

### Go

Go 1.22 or newer; standard library only.

```sh
go get github.com/azutoolkit/joobq-sdk-go
```

### Rust

Rust, 2021 edition; it brings `ureq` (rustls), `serde`, `serde_json` and `signal-hook`.

```sh
cargo add joobq
```

### Java

Java 17 or newer; JDK only (`java.net.http`). **Not on Maven Central yet**: copy the source folder `java/src` (the
class is `io.joobq.JoobQClient`) from [joobq-sdks](https://github.com/azutoolkit/joobq-sdks) into your project and compile it with your sources.

### PHP

PHP 8.1 or newer with the `curl` and `json` extensions; `pcntl` and `posix` for a pool of worker processes and a graceful
shutdown. The namespace is `JoobQ`.

```sh
composer require azutoolkit/joobq
```

```php
require __DIR__ . '/vendor/autoload.php';
```

### .NET

.NET 8 or newer; nothing outside the base class library. **Not on NuGet yet**: copy `dotnet/JoobQClient.cs`
(namespace `JoobQ`) from [joobq-sdks](https://github.com/azutoolkit/joobq-sdks) into your project folder, where the compiler picks it up with your own files.

### Elixir

Elixir 1.16 or newer; it brings `finch`, `jason` and `telemetry`. The package is `joobq_ex` and the module `JoobQ`. It is
**not on Hex yet**, and no package of that name on Hex comes from this project until its first release: do not install
it from Hex before then. Take it from the joobq-sdks repository, as a git dependency on its `elixir` folder pinned to
the release tag of your server (`sparse:` checks out only that folder), or as a path dependency on a checkout:

```elixir
# mix.exs, from git, pinned to your server's release tag
{:joobq_ex, git: "https://github.com/azutoolkit/joobq-sdks.git", sparse: "elixir", tag: "v0.8.0"}

# mix.exs, from a checkout of the repository
{:joobq_ex, path: "../joobq-sdks/elixir"}
```

After the first Hex release the line is `{:joobq_ex, "~> 0.8.0"}`.

The SDK runs inside your application, under its supervision tree. Start an instance as a child of your supervisor; with
`:queues` it is also a worker:

```elixir
children = [
  {JoobQ,
   url: "https://joobqui.example.com",
   token: System.fetch_env!("JOOBQ_SDK_TOKEN"),
   queues: ["mail"],
   workers: [MyApp.Welcome]}
]
```

Its options, calls and telemetry events are in the SDK's
[README](https://github.com/azutoolkit/joobq-sdks/blob/main/elixir/README.md).

Every SDK version matches the JoobQUI server it was generated with, and an SDK talks to a server of its own version or
later: install the SDK that matches your server, or an older one.

## Reference the SDK in code

How the repository's own example workers reference the SDK. They run against the checkout, so their manifests use paths
(a Go `replace`, a Cargo `path`); with a registry install you skip that line and keep the rest (the Crystal worker uses the
`joobq` shard):

<!-- snippet:sdk-install -->
::: code-group

```crystal [Crystal]
require "joobq"
require "joobq/pro"
```

```python [Python]
sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "..", "..", "sdks", "python"))

from joobq import (  # noqa: E402
    JoobQClient, JoobQWorker, NonRetryableError, compensation, gate, input, job, output, retry_policy, update_input, workflow,
)
```

```ts [TypeScript]
import {
  type ExecutionContext,
  type TaskMiddleware,
  JoobQClient,
  JoobQWorker,
  NonRetryableError,
  compensation,
  defineJob,
  gate,
  input,
  output,
  retryPolicy,
  updateInput,
  workflow,
} from '../../../sdks/typescript/src/index.ts'
```

```ruby [Ruby]
require_relative "../../../sdks/ruby/lib/joobq"
```

```go [Go]
require github.com/azutoolkit/joobq-sdk-go v0.1.0

replace github.com/azutoolkit/joobq-sdk-go => ../../../sdks/go
```

```toml [Rust]
joobq = { path = "../../../sdks/rust" }
```

```sh [Java]
build) rm -rf classes && javac -d classes ../../../sdks/java/src/main/java/io/joobq/JoobQClient.java Worker.java ;;
```

```php [PHP]
require_once __DIR__ . '/../../../sdks/php/src/JoobQClient.php';
```

```xml [.NET]
<ItemGroup>
  <Compile Include="../../../sdks/dotnet/JoobQClient.cs" Link="JoobQClient.cs" />
</ItemGroup>
```

```elixir [Elixir]
# mix.exs: {:joobq_ex, path: "../../../sdks/elixir"}
```

:::

*Tested against a real server in every language shown.*
<!-- /snippet -->

## Connect

An SDK needs the server's origin and the SDK token (`JOOBQUI_SDK_TOKEN` on the server). Every call carries
`Authorization: Bearer <token>`. The examples read them from `JOOBQ_GATEWAY_URL` and `JOOBQ_SDK_TOKEN`:

<!-- snippet:worker -->
::: code-group

```crystal [Crystal]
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
```

```python [Python]
client = JoobQClient(os.environ["JOOBQ_GATEWAY_URL"], os.environ["JOOBQ_SDK_TOKEN"])
worker = JoobQWorker(client, WORKER_ID, [QUEUE, WF_QUEUE], **WORKER_OPTIONS)
for j in JOBS:
    worker.register_job(j)
for bp in blueprints():
    worker.register_workflow(bp)
suite_settings(worker)  # test suite only: its middleware
worker.start()
```

```ts [TypeScript]
const client = new JoobQClient(env('JOOBQ_GATEWAY_URL'), env('JOOBQ_SDK_TOKEN'))
const worker = new JoobQWorker(client, { workerId: WORKER_ID, taskQueues: [QUEUE, WF_QUEUE], ...WORKER_OPTIONS })
for (const j of jobs) worker.registerJob(j)
for (const w of workflows) worker.registerWorkflow(w)
suiteSettings(worker) // test suite only: its middleware
await worker.start()
```

```ruby [Ruby]
client = JoobQ::Client.new(gateway_url: ENV.fetch("JOOBQ_GATEWAY_URL"), token: ENV.fetch("JOOBQ_SDK_TOKEN"))
worker = JoobQ::Worker.new(client: client, worker_id: WORKER_ID, task_queues: [QUEUE, WF_QUEUE], **WORKER_OPTIONS)
JOBS.each { |j| worker.register_job(j) }
workflows.each { |w| worker.register_workflow(w) }
suite_settings(worker) # test suite only: its middleware
worker.start
```

```go [Go]
client := joobq.NewClient(os.Getenv("JOOBQ_GATEWAY_URL"), os.Getenv("JOOBQ_SDK_TOKEN"))
worker := joobq.NewWorker(client, workerID, []string{queue, wfQueue})
worker.Concurrency = 8
for _, j := range jobs {
	worker.RegisterJob(j)
}
for _, w := range workflows {
	worker.RegisterWorkflow(w)
}
suiteSettings(worker) // test suite only: lease TTL, service name, middleware
if err := worker.Run(context.Background()); err != nil {
	fmt.Fprintln(os.Stderr, err)
	os.Exit(1)
}
```

```rust [Rust]
let mut client = JoobQClient::new(var("JOOBQ_GATEWAY_URL"), var("JOOBQ_SDK_TOKEN"));
client.service_name = Some(format!("conformance-{}", lang));
let mut worker = Worker::new(client, worker_id, vec![queue.clone(), wf_queue.clone()]);
worker.concurrency = 8;
for j in jobs {
    worker = worker.register_job(j);
}
for w in workflows {
    worker = worker.register_workflow(w);
}
worker = suite_settings(worker); // test suite only: lease TTL, middleware
if let Err(e) = worker.run() {
    eprintln!("{}", e);
    std::process::exit(1);
}
```

```java [Java]
JoobQClient client = new JoobQClient(System.getenv("JOOBQ_GATEWAY_URL"), System.getenv("JOOBQ_SDK_TOKEN"));
JoobQWorker worker = new JoobQWorker(client, WORKER_ID, List.of(QUEUE, WF_QUEUE)).concurrency(8);
jobs.forEach(worker::register);
workflows.forEach(worker::register);
suiteSettings(client, worker); // test suite only: lease TTL, service name, middleware
worker.run();
```

```php [PHP]
$client = new JoobQClient((string)getenv('JOOBQ_GATEWAY_URL'), (string)getenv('JOOBQ_SDK_TOKEN'));
$worker = new JoobQWorker($client, WORKER_ID, [QUEUE, WF_QUEUE], ...$workerOptions);
foreach (JOBS as $job) {
    $worker->registerJob($job);
}
foreach ($workflows as $w) {
    $worker->registerWorkflow($w);
}
suite_settings($worker); // test suite only: its middleware
$worker->run();
```

```csharp [.NET]
var client = new JoobQClient(Env("JOOBQ_GATEWAY_URL"), Env("JOOBQ_SDK_TOKEN"));
var worker = new JoobQWorker(client, WorkerId, new[] { Queue, WfQueue }) { Concurrency = 8 };
foreach (var j in jobs) worker.Register(j);
foreach (var w in workflows) worker.Register(w);
SuiteSettings(client, worker); // test suite only: lease TTL, service name, middleware
await worker.RunAsync();
```

```elixir [Elixir]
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
```

:::

*Tested against a real server in every language shown.*
<!-- /snippet -->

The samples are the workers of the SDK test suite, so they carry its names: choose a worker id and queues of your own, and
leave out the line marked `test suite only`. The Crystal tab is a worker on the `joobq` shard, which takes neither variable.

Register each job and workflow before starting: `register_job` adds a job (its queue joins the worker's queues),
`register_workflow` a workflow blueprint (its task queue joins them, and its steps' handlers are registered), and
`handle_job(job_type, handler)` adds a bare job handler by name (Python names; the other SDKs have the same calls in their
own style, as the tabs show). On start the worker registers its blueprints (`POST /sdk/blueprints`), then itself
(`POST /sdk/workers/register`), and runs up to `concurrency` tasks at once. It registers again every 10 seconds: that is
its heartbeat on the **Workers** page. At shutdown it deregisters (`POST /sdk/workers/:id/deregister`).

## How a worker runs

No handler waits for HTTP: the SDK's transport makes every gateway call beside the handlers.

```mermaid
sequenceDiagram
  autonumber
  participant W as SDK worker
  participant G as SDK gateway
  participant R as Redis
  W->>G: POST /sdk/blueprints (each workflow)
  W->>G: POST /sdk/workers/register
  loop the poller
    W->>G: POST /sdk/tasks/poll (timeout_ms 5000, up to concurrency + prefetch)
    G->>R: claim the task, record the lease
    Note over G,R: on an empty queue the poll waits, woken through pub/sub when a task lands
    G-->>W: leased tasks
  end
  par the heartbeater
    W->>G: POST /sdk/tasks/heartbeat (every third of lease_ttl_ms, every lease held)
  and the handlers
    W->>W: run up to concurrency tasks at once
  end
  W->>G: POST /sdk/tasks/ack (up to 100 outcomes, 5 ms after the first)
  G->>R: complete, retry with backoff, or dead letter
  W->>G: POST /sdk/workers/register (every 10 s: the Workers page heartbeat)
  W->>G: POST /sdk/workers/:id/deregister (on SIGTERM or SIGINT)
```

- **The poller** long-polls `POST /sdk/tasks/poll` (`timeout_ms` 5000) for as many tasks as fit in `concurrency +
  prefetch` (`prefetch` defaults to `max(1, concurrency / 2)`). A poll waiting on an empty queue is woken through Redis
  pub/sub the moment a task lands. Long-poll is the only delivery: `delivery_mode: "push"` is refused with `422`.
- **The acker** sends outcomes with `POST /sdk/tasks/ack`, up to 100 per call, once 100 are queued or 5 ms after the first.
  The outcome queue holds `4 x concurrency`; when it is full, handlers wait (back-pressure).
- **The heartbeater** renews every lease the worker holds with one `POST /sdk/tasks/heartbeat` every third of the lease
  (`lease_ttl_ms`, 30 s by default).
- A lease that is not renewed expires: the task is queued again with one retry used (a job with none left goes to the dead
  letter queue as `LeaseExpired`). Delivery is **at least once**, so make handlers idempotent.
- The single-task routes `POST /sdk/tasks/:token/heartbeat`, `POST /sdk/tasks/:token/complete` and
  `POST /sdk/tasks/:token/fail` stay, for tools and for code outside a running worker's transport; a handler's own
  `ctx.heartbeat()` uses the first for a step with `heartbeat_ms`.
- When the gateway cannot be reached or answers 5xx, the SDK waits 250 ms, doubling up to 5 s, and goes on.
- **Shutdown**: SIGTERM or SIGINT (or `stop()`) stops polling, runs what it holds, sends the outcomes and deregisters,
  within 30 s by default.

Python, Ruby and Rust use threads, Go goroutines, Java threads, .NET tasks, TypeScript async loops. **PHP** forks:
whenever ext-pcntl and ext-posix are loaded (whatever `concurrency` is) the worker is a parent that makes the gateway
calls and a pool of `concurrency` processes that run one task at a time. Each process is a copy of your booted
application made at the fork, so open connections lazily or in `onProcessStart: fn () => ...`, which each process calls
once before it takes tasks (like Resque's `after_fork`). A process whose hook throws logs the error and ends without a
task; the next one starts after a growing pause, and after 5 in a row the worker stops with an exception. Without
ext-pcntl or ext-posix it runs one task at a time in one process and does not call `onProcessStart`.

Every SDK follows the same rules, and every language is tested against a real server.
