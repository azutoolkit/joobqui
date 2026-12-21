# Quickstart: from nothing to your first job

This page takes you the whole way: from an empty host to a job that your own code has run, on a JoobQ server you host
yourself. Follow it from top to bottom, in one sitting. Every step ends with what you should see, so you always know
you are on track.

When you finish you will have:

- a JoobQ server on your own host, with its own PostgreSQL and Redis, served over HTTPS;
- an administrator account on it;
- a worker in your own language that has run its first job.

JoobQ is free and MIT licensed. There is no account to create with us, no licence key and nothing to buy: the server
makes no call to JoobQ.

The six steps of this page. The server, its data and your jobs stay on your side.

On your host, with Docker Compose:

1. [Get JoobQ](#1-get-joobq)
2. [Start it](#2-start-it)
3. [Set it up](#3-set-it-up)
4. [Create the first administrator](#4-create-the-first-administrator)

In your application, in your own code:

5. [Run your first worker](#5-run-your-first-worker)
6. [Watch a job complete](#6-watch-a-job-complete)

## Before you begin

You need two things:

- **A host with Docker and Docker Compose.** One machine is enough: the server, PostgreSQL and Redis run on it together.
- **A domain name that points at that host**, with ports 80 and 443 reachable. This guide calls it `jobs.example.com`.
  The server gets its certificate from Let's Encrypt by itself. No domain yet? See
  [Trying it on a laptop](#trying-it-on-a-laptop).

## 1. Get JoobQ

JoobQ ships as one container image, `ghcr.io/azutoolkit/joobqui-selfhosted`. It is public: there is nothing to sign
in to and nothing to unpack. Docker pulls it when you start the server. All you write are three small files that
describe what runs beside it.

On your host, make a folder for them:

```sh
mkdir -p joobq/deploy && cd joobq
```

**`deploy/selfhosted.compose.yml`** runs the server with its own PostgreSQL and Redis, and Caddy in front for HTTPS:

```yaml
name: joobqui-selfhosted
x-hardened: &hardened
  read_only: true
  tmpfs: ['/tmp:size=16m,noexec,nosuid']
  cap_drop: [ALL]
  security_opt: [no-new-privileges:true]
  init: true
  stop_grace_period: 60s
services:
  postgres:
    image: postgres:17.9-alpine
    environment:
      POSTGRES_DB: joobqui
      POSTGRES_USER: joobqui
      POSTGRES_PASSWORD: ${POSTGRES_PASSWORD:?Set POSTGRES_PASSWORD in deploy/.env (openssl rand -hex 24)}
    networks: [backend]
    volumes: [selfhosted_postgres:/var/lib/postgresql/data]
    healthcheck:
      test: [CMD-SHELL, 'pg_isready -U joobqui -d joobqui']
      interval: 5s
      timeout: 3s
      retries: 20
    restart: unless-stopped
  redis:
    image: redis:7.4.8-alpine
    command: [redis-server, --appendonly, 'yes', --maxmemory-policy, noeviction]
    networks: [backend]
    volumes: [selfhosted_redis:/data]
    healthcheck:
      test: [CMD, redis-cli, ping]
      interval: 5s
      timeout: 3s
      retries: 20
    restart: unless-stopped
  app:
    <<: *hardened
    image: ${JOOBQUI_SELF_HOSTED_IMAGE:-ghcr.io/azutoolkit/joobqui-selfhosted:latest}
    environment:
      HOST: 0.0.0.0
      PORT: '4000'
      # What the setup page offers for Redis and PostgreSQL: the two services above.
      JOOBQUI_SETUP_SUGGEST_REDIS_URL: redis://redis:6379
      JOOBQUI_SETUP_SUGGEST_DATABASE_URL: postgres://joobqui@postgres:5432/joobqui
      # Caddy sets X-Real-IP to the caller's address, so rate limits count callers, not Caddy.
      JOOBQUI_CLIENT_IP_HEADER: ${JOOBQUI_CLIENT_IP_HEADER-X-Real-IP}
    # The connections and the secrets the server generates: back this volume up.
    volumes: ['selfhosted_data:/data']
    networks: [default, backend]
    ports: ['127.0.0.1:${JOOBQUI_SELF_HOSTED_PORTS:-4100-4109}:4000']
    deploy:
      replicas: ${JOOBQUI_SELF_HOSTED_REPLICAS:-1}
    depends_on:
      postgres: {condition: service_healthy}
      redis: {condition: service_healthy}
    restart: unless-stopped
  caddy:
    image: caddy:2.11.2-alpine
    profiles: [https]
    environment:
      JOOBQUI_DOMAIN: ${JOOBQUI_SELF_HOSTED_DOMAIN:-localhost}
    ports: ['80:80', '443:443']
    volumes: ['./Caddyfile.selfhosted:/etc/caddy/Caddyfile:ro', 'selfhosted_caddy_data:/data', 'selfhosted_caddy_config:/config']
    depends_on: [app]
    restart: unless-stopped
networks:
  # No route out and no published ports: only the server reaches PostgreSQL and Redis.
  backend:
    internal: true
volumes:
  selfhosted_data:
  selfhosted_postgres:
  selfhosted_redis:
  selfhosted_caddy_data:
  selfhosted_caddy_config:
```

**`deploy/Caddyfile.selfhosted`** tells Caddy to terminate TLS for your domain and pass requests on:

```txt
{$JOOBQUI_DOMAIN} {
  encode zstd gzip
  reverse_proxy {
    dynamic a app 4000 {
      refresh 10s
    }
    lb_policy round_robin
    health_uri /joobq/health/check
    health_interval 10s
    # Replaces whatever the client sent: the server trusts only this value.
    header_up X-Real-IP {remote_host}
  }
}
```

**`deploy/.env`** holds the only two values you choose, the database password and your domain:

```sh
echo "POSTGRES_PASSWORD=$(openssl rand -hex 24)" > deploy/.env
echo "JOOBQUI_SELF_HOSTED_DOMAIN=jobs.example.com" >> deploy/.env
```

::: tip Pin the version in production
`:latest` follows the newest build. For a server you depend on, add
`JOOBQUI_SELF_HOSTED_IMAGE=ghcr.io/azutoolkit/joobqui-selfhosted:vX.Y.Z` to `deploy/.env`: see
[Image tags](./operate/upgrading.md#image-tags). Already have PostgreSQL and Redis of your own? Run
[a single container](./operate/deploy/container.md) instead.
:::

**You should have:** a `deploy/` folder with those three files in it.

## 2. Start it

```sh
docker compose -f deploy/selfhosted.compose.yml --env-file deploy/.env --profile https up -d
```

Docker pulls the images and starts PostgreSQL and Redis on a network of their own, unreachable from outside, then the
server, then Caddy with a certificate for your domain.

The server now waits for you. Until it is set up it serves only a setup page, guarded by a one-time code in its log:

```sh
docker compose -f deploy/selfhosted.compose.yml --env-file deploy/.env logs app | grep -A4 "not set up yet"
```

**You should see:** a few lines starting with "JoobQ is not set up yet", with the setup code. The code changes every
time the server starts, until setup is finished.

## 3. Set it up

1. Open `https://jobs.example.com/` and enter the setup code.
2. Check the **Public address**: `https://jobs.example.com`. The page fills it in from the address you opened. Links
   in mail and the single sign-on redirect are built from it.
3. Enter the connections. The page offers the two that came with the Compose file:
   - **Redis**: host `redis`, port `6379`.
   - **PostgreSQL**: `postgres://joobqui@postgres:5432/joobqui`. Type the password from `deploy/.env` in the password
     field.
4. Choose **Test connections**: both lines should say "Connected".
5. Choose **Save and start**.

The server saves the address and the connections, encrypted, in its data volume, generates its own secrets, creates
its tables and restarts into the console. The page sends you to the sign-in page when it is back. Then check it:

```sh
docker compose -f deploy/selfhosted.compose.yml --env-file deploy/.env exec app ./joobqui doctor
```

**You should see:** `{"status":"ok","database":true,"redis":true,"session":true}`.

## 4. Create the first administrator

A new server has no accounts, and sign-up is closed by default. Make the first account from the command line. The
first account is an admin:

```sh
docker compose -f deploy/selfhosted.compose.yml --env-file deploy/.env exec app ./joobqui accounts:create admin@example.com admin
```

The two arguments are the email and a user name. The command asks for the password twice: 8 characters or more, with
upper and lower case letters, a digit and a special character.

Then open `https://jobs.example.com/ui/` and sign in with that email and password.

**You should see:** the console, with you signed in. Your server is ready for work. To let other people in, see
[Accounts, SSO, 2FA, roles](./operate/access.md).

## 5. Run your first worker

A worker is your own program. It runs inside your application, picks up jobs from the server over HTTPS and runs your
code. It needs two values: the server's address, and a token.

**Set the token.** In the console, open **Settings → Security**. Next to **SDK gateway token** choose **Set**, enter a
long random value and choose **Save**. It applies within seconds.

```sh
openssl rand -hex 32
```

![The console's Settings page on its Security tab, with the SDK gateway token field among the security settings and a Save button.](./screenshots/settings-security-light.webp)

*Settings → Security: the SDK gateway token every worker sends (mock data).*

**Write the worker.** This one does a single thing: it handles the job type `welcome.email` on the queue `default`.
A job is a named handler: a returned value completes it, an exception fails it. Pick your language in the tabs and save the program as it is: it is complete.

<!-- snippet:first-worker -->
::: code-group

```python [Python]
import os

from joobq import JoobQClient, JoobQWorker, job


@job("welcome.email", queue="default")
def welcome_email(payload, ctx):
    print(f"Welcome email sent to {payload['to']}")
    return {"sent_to": payload["to"]}


client = JoobQClient(os.environ["JOOBQ_GATEWAY_URL"], os.environ["JOOBQ_SDK_TOKEN"])
worker = JoobQWorker(client, "welcome-worker-1", ["default"])
worker.register_job(welcome_email)
worker.start()
```

```ts [TypeScript]
import { JoobQClient, JoobQWorker, defineJob } from 'joobq'

const welcomeEmail = defineJob({
  name: 'welcome.email',
  queue: 'default',
  perform: async (payload) => {
    console.log(`Welcome email sent to ${payload.to}`)
    return { sent_to: payload.to }
  },
})

const client = new JoobQClient(process.env.JOOBQ_GATEWAY_URL!, process.env.JOOBQ_SDK_TOKEN!)
const worker = new JoobQWorker(client, { workerId: 'welcome-worker-1', taskQueues: ['default'] })
worker.registerJob(welcomeEmail)
await worker.start()
```

```ruby [Ruby]
require "joobq"

class WelcomeEmail
  include JoobQ::Job
  job_name "welcome.email"
  queue "default"

  def self.perform(payload, ctx)
    puts "Welcome email sent to #{payload["to"]}"
    { "sent_to" => payload["to"] }
  end
end

client = JoobQ::Client.new(gateway_url: ENV.fetch("JOOBQ_GATEWAY_URL"), token: ENV.fetch("JOOBQ_SDK_TOKEN"))
worker = JoobQ::Worker.new(client: client, worker_id: "welcome-worker-1", task_queues: ["default"])
worker.register_job(WelcomeEmail)
worker.start
```

```go [Go]
package main

import (
	"context"
	"fmt"
	"log"
	"os"

	joobq "github.com/azutoolkit/joobq-sdk-go"
)

func main() {
	welcomeEmail := joobq.DefineJob("welcome.email", joobq.JobOptions{Queue: "default"},
		func(payload map[string]any, ec *joobq.ExecutionContext) (any, error) {
			fmt.Println("Welcome email sent to", payload["to"])
			return map[string]any{"sent_to": payload["to"]}, nil
		})

	client := joobq.NewClient(os.Getenv("JOOBQ_GATEWAY_URL"), os.Getenv("JOOBQ_SDK_TOKEN"))
	worker := joobq.NewWorker(client, "welcome-worker-1", []string{"default"})
	worker.RegisterJob(welcomeEmail)
	if err := worker.Run(context.Background()); err != nil {
		log.Fatal(err)
	}
}
```

```rust [Rust]
use joobq::{json, ExecutionContext, JobDef, JoobQClient, Value, Worker};
use std::env;

fn main() {
    let welcome_email = JobDef::new("welcome.email", "default", |payload: Value, _ctx: &ExecutionContext| {
        println!("Welcome email sent to {}", payload["to"].as_str().unwrap_or_default());
        Ok(json!({ "sent_to": payload["to"] }))
    });

    let gateway_url = env::var("JOOBQ_GATEWAY_URL").expect("JOOBQ_GATEWAY_URL is not set");
    let token = env::var("JOOBQ_SDK_TOKEN").expect("JOOBQ_SDK_TOKEN is not set");
    let client = JoobQClient::new(gateway_url, token);
    let worker = Worker::new(client, "welcome-worker-1", vec!["default".to_string()]).register_job(welcome_email);
    if let Err(error) = worker.run() {
        eprintln!("{error}");
    }
}
```

```java [Java]
import io.joobq.JoobQClient;
import io.joobq.JoobQClient.JobDefinition;
import io.joobq.JoobQClient.JoobQWorker;
import java.util.List;
import java.util.Map;

public class WelcomeWorker {
    public static void main(String[] args) throws Exception {
        JobDefinition welcomeEmail = JobDefinition.of("welcome.email", "default", 3, (payload, ctx) -> {
            Object to = ((Map<?, ?>) payload).get("to");
            System.out.println("Welcome email sent to " + to);
            return Map.of("sent_to", to);
        });

        JoobQClient client = new JoobQClient(System.getenv("JOOBQ_GATEWAY_URL"), System.getenv("JOOBQ_SDK_TOKEN"));
        JoobQWorker worker = new JoobQWorker(client, "welcome-worker-1", List.of("default"));
        worker.register(welcomeEmail);
        worker.run();
    }
}
```

```php [PHP]
<?php
declare(strict_types=1);

require_once 'JoobQClient.php';

use JoobQ\ExecutionContext;
use JoobQ\Job;
use JoobQ\JoobQClient;
use JoobQ\JoobQWorker;

final class WelcomeEmail extends Job
{
    public static function jobName(): string
    {
        return 'welcome.email';
    }

    public static function perform(array $payload, ExecutionContext $ctx): mixed
    {
        echo "Welcome email sent to {$payload['to']}\n";
        return ['sent_to' => $payload['to']];
    }
}

$client = new JoobQClient((string)getenv('JOOBQ_GATEWAY_URL'), (string)getenv('JOOBQ_SDK_TOKEN'));
$worker = new JoobQWorker($client, 'welcome-worker-1', ['default']);
$worker->registerJob(WelcomeEmail::class);
$worker->run();
```

```csharp [.NET]
using System;
using System.Collections.Generic;
using System.Threading.Tasks;
using JoobQ;

var welcomeEmail = JobDefinition.Define("welcome.email", "default", 3, (payload, ctx) =>
{
    var to = payload?["to"]?.GetValue<string>();
    Console.WriteLine($"Welcome email sent to {to}");
    return Task.FromResult<object?>(new Dictionary<string, object?> { ["sent_to"] = to });
});

var client = new JoobQClient(
    Environment.GetEnvironmentVariable("JOOBQ_GATEWAY_URL")!,
    Environment.GetEnvironmentVariable("JOOBQ_SDK_TOKEN")!);
var worker = new JoobQWorker(client, "welcome-worker-1", new[] { "default" });
worker.Register(welcomeEmail);
await worker.RunAsync();
```

```elixir [Elixir]
Mix.install([{:joobq_ex, git: "https://github.com/azutoolkit/joobq-sdks.git", sparse: "elixir", tag: "v0.8.0"}])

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
```

:::

::: details Not in every language
- **Crystal:** A Crystal application runs its jobs on the `joobq` shard, straight from Redis, not through the server's SDK gateway: see [SDKs: install and connect](https://azutoolkit.org/docs/joobqui/develop/).
:::

*Tested against a real server in every language shown.*
<!-- /snippet -->

**Run it.** The worker reads the server's address and the token from its environment:

```sh
export JOOBQ_GATEWAY_URL=https://jobs.example.com
export JOOBQ_SDK_TOKEN=<the SDK gateway token>
```

Then install the SDK and start the program:

::: code-group

```sh [Python]
# the program above, saved as worker.py
pip install joobq
python worker.py
```

```sh [TypeScript]
# the program above, saved as worker.ts; Node 22.18 or later runs TypeScript as it is
npm install joobq
node worker.ts
```

```sh [Ruby]
# the program above, saved as worker.rb
gem install joobq
ruby worker.rb
```

```sh [Go]
# the program above, saved as main.go in a directory of its own
go mod init welcome
go get github.com/azutoolkit/joobq-sdk-go
go run .
```

```sh [Rust]
cargo new welcome && cd welcome   # then put the program above in src/main.rs
cargo add joobq
cargo run
```

```sh [Java]
# the program above, saved as WelcomeWorker.java, with the SDK's JoobQClient.java beside it
javac -d classes JoobQClient.java WelcomeWorker.java
java -cp classes WelcomeWorker
```

```sh [PHP]
# the program above, saved as worker.php, with the SDK's JoobQClient.php beside it
php worker.php
```

```sh [.NET]
dotnet new console -o welcome && cd welcome   # then put the program above in Program.cs,
                                              # and the SDK's JoobQClient.cs beside it
dotnet run
```

```sh [Elixir]
# the program above, saved as worker.exs: its Mix.install line takes joobq_ex from the joobq-sdks repository at a
# release tag; after the first Hex release it becomes {:joobq_ex, "~> <version>"}
elixir worker.exs
```

:::

Python, TypeScript, Ruby, Go and Rust install from their package registries. The Java, PHP and .NET SDKs are one source
file each and are not on their registries yet, and Elixir is not on Hex yet (it installs from the repository by tag): [SDKs: install and connect](./develop/README.md) covers them,
and Crystal.

The worker keeps running and prints nothing until it has a job. Every worker process needs a worker id of its own:
`welcome-worker-1` is this one's.

**You should see:** your worker on the console's **Workers** page within a few seconds, with its queues.

![The console's Workers page: one card per worker node with its team, service, process id, version, uptime, fibers in use, CPU, memory and queues.](./screenshots/workers-light.webp)

*The Workers page: every registered worker and what it serves (mock data).*

## 6. Watch a job complete

Now give it something to do. Your application enqueues jobs with the same SDK; for a first one, a single request to
the server is enough:

```sh
curl -sS -X POST "$JOOBQ_GATEWAY_URL/api/v1/sdk/jobs" \
  -H "Authorization: Bearer $JOOBQ_SDK_TOKEN" \
  -H "Content-Type: application/json" \
  -d '{"queue":"default","job_type":"welcome.email","payload":{"to":"ada@example.com"}}'
```

The server answers `201` with the job's id, and hands the job to your worker.

**You should see:** `Welcome email sent to ada@example.com` in your worker's output. In the console, the queue `default` is now on the
**Queues** page. The **Jobs** page lists jobs that are waiting, delayed, retrying or processing, so a job that finishes
this quickly has already left it.

That is the whole journey. You have a JoobQ server on your own host, and your code is running jobs on it.

## Show it to your team

Three things worth showing on the first day, with the server and the worker you have just set up. Each uses the
`JOOBQ_GATEWAY_URL` and `JOOBQ_SDK_TOKEN` of step 5.

**Throughput and latency.** Enqueue a few hundred jobs and open the console's **Overview** page:

```sh
for i in $(seq 1 300); do
  curl -sS -o /dev/null -X POST "$JOOBQ_GATEWAY_URL/api/v1/sdk/jobs" \
    -H "Authorization: Bearer $JOOBQ_SDK_TOKEN" \
    -H "Content-Type: application/json" \
    -d "{\"queue\":\"default\",\"job_type\":\"welcome.email\",\"payload\":{\"to\":\"user$i@example.com\"}}"
done
```

The page charts completed jobs per second and the p50, p95 and p99 latency while your worker drains the queue.

**A failed job, found and re-driven.** Enqueue a job that your worker has no handler for:

```sh
curl -sS -X POST "$JOOBQ_GATEWAY_URL/api/v1/sdk/jobs" \
  -H "Authorization: Bearer $JOOBQ_SDK_TOKEN" \
  -H "Content-Type: application/json" \
  -d '{"queue":"default","job_type":"invoice.send","payload":{"invoice":1042}}'
```

The worker takes it, finds no handler named `invoice.send` and reports a failure that is not retried
([JQ-901](./reference/error-codes.md#JQ-901)). Open **Dead letters**: the job is there with its error class and
message, and its row opens the stack trace. This is where a failure is diagnosed. Once the fix is deployed (here, a
worker that handles `invoice.send`), **Re-drive** puts the job back on its queue. See
[Dead letters](./develop/dead-letters.md).

**A sealed field.** Enqueue a job with one field encrypted, delayed by ten minutes so that it stays where you can look
at it:

```sh
curl -sS -X POST "$JOOBQ_GATEWAY_URL/api/v1/sdk/jobs" \
  -H "Authorization: Bearer $JOOBQ_SDK_TOKEN" \
  -H "Content-Type: application/json" \
  -d '{"queue":"default","job_type":"welcome.email","payload":{"to":"ada@example.com","locale":"en"},"encrypt_fields":["to"],"delay_ms":600000}'
```

Copy the job's id from the answer and paste it into **Find a job by jid** on the **Jobs** page: `to` reads
`[encrypted]`, `locale` is plain. The value is sealed with AES-256-GCM, under a key the setup page generated, in Redis, in
backups and in the console. Ten minutes later your worker runs the job and prints the address: only the handler sees
the plain value. See [Payload encryption](./develop/encryption.md).

## Trying it on a laptop

No domain to hand? The same six steps work on your own machine, with two differences.

1. **Start without Caddy.** Add two lines to `deploy/.env`, and leave `--profile https` out of every command. The server
   is then at `http://localhost:4000`:

   ```sh
   echo "JOOBQUI_SELF_HOSTED_PORTS=4000" >> deploy/.env
   echo "JOOBQUI_CLIENT_IP_HEADER=" >> deploy/.env
   ```

2. **Borrow an https address.** The setup page accepts only an `https://` public address, and `http://localhost` is
   refused. Run a tunnel that forwards an https address to `localhost:4000`, and enter the tunnel's address as the
   public address in step 3. Open the console at that address too: the session cookie is marked `Secure`. A worker on
   the same machine can use `http://localhost:4000` as its `JOOBQ_GATEWAY_URL`.

A tunnel that hands out a new address each time it starts leaves the saved public address out of date. Change it in
**Settings → Connections** and restart: see [Settings in the console](./operate/configuration.md).

## If something is not right

| What you see | Where to look |
|---|---|
| The setup code is lost, or the page asks for it again | [The setup code is lost](./troubleshooting/server-start.md#the-setup-code-is-lost-or-the-setup-page-asks-for-it-again) |
| **Save and start** names a field that needs attention | [The setup page does not save](./troubleshooting/server-start.md#the-setup-page-does-not-save) |
| After **Save and start** the page stays on "The server is restarting", and the log says `reading the event stream failed` | An image from before this was fixed ignored a Redis host and port saved by the setup page. Update it: `docker compose -f deploy/selfhosted.compose.yml --env-file deploy/.env --profile https pull`, then the `up -d` of [step 2](#2-start-it). What you saved is kept |
| The container restarts, or `doctor` prints a `false` | [The server will not start](./troubleshooting/server-start.md) |
| Sign-in is refused | [Sign-in and access](./troubleshooting/access.md) |
| `503 sdk_token_not_configured` or `401 sdk_token_required` | [The SDK token](./troubleshooting/workers.md#503-sdk_token_not_configured-401-sdk_token_required) |
| The worker is not on the **Workers** page | [The worker does not show](./troubleshooting/workers.md#the-worker-does-not-show-on-the-workers-page) |

## Where next

- [**Write real jobs**](./develop/jobs.md): Retries with backoff, delays, schedules, unique jobs, the dead letter queue.
- [**Durable workflows**](./develop/workflows/README.md) (Pro): Steps the engine conducts, with retries, sagas, signals and timers.
- [**Scale your workers**](./workers/scale.md): More throughput: concurrency, more workers, and what to expect.
- [**Back it up**](./operate/retention.md): The data volume and the database, before the first job that matters.
