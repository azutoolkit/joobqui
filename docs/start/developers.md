---
title: For developers
---

# For developers

You write the handlers; the server keeps the rules. Jobs and workflows are code in your own language: Crystal on the JoobQ
libraries, or Python, TypeScript, Ruby, Go, Rust, Java, PHP, .NET or Elixir through a thin SDK that talks to the server's SDK
gateway over HTTPS. Every example in this documentation is tested against a real server in all ten languages, so what you copy
is what is tested.

## Your first hour

- [**Run a server**](../quickstart.md): From nothing to a running server, a worker and a first job.
- [**Install an SDK and connect**](../develop/README.md): Reference the SDK, give it the origin and the SDK token, start a worker.
- [**Define and enqueue jobs**](../develop/jobs.md): Retries with backoff, delays, run-at, options, the dead letter queue.
- [**Write a workflow**](../develop/workflows/README.md) (Pro): Steps the engine conducts, with references between them.

## Pick your language

Python, TypeScript, Ruby, Go and Rust install from their package registries (`pip install joobq`, `npm install joobq`,
`gem install joobq`, `go get github.com/azutoolkit/joobq-sdk-go`, `cargo add joobq`); Java, PHP, .NET and Elixir are not on a
registry yet, so copy `sdks/<language>/` and reference it by path. This is how the repository's example worker in each
language references the SDK (by path, since it runs against the checkout):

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

## Then

- [**Schedules**](../develop/schedules.md): Cron or every, from code or YAML; workflow schedules with Pro.
- [**Unique jobs**](../develop/unique-jobs.md): A unique key held while locked (Core) or until executed (Pro).
- [**Middleware and request context**](../develop/middleware.md): Your application's own dependencies and the request context in every handler.
- [**Request context**](../develop/request-context.md): Attach a tenant and request id to a job, and read them in any language.
- [**Payload encryption**](../develop/encryption.md): Fields sealed before the job is stored.
- [**Sagas and compensation**](../develop/workflows/sagas.md) (Pro): Undo the completed steps when a later one fails for good.
- [**Signals and timers**](../develop/workflows/signals-timers.md) (Pro): Durable waits that survive any worker crash.

When something does not behave, start with [Troubleshooting](../troubleshooting/README.md) and the
[Best practices](../best-practices.md). Every route and field is in the [REST API reference](../reference/rest-api.md).
