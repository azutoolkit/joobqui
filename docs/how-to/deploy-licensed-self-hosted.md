---
description: >-
  From purchase to a running worker: buy a self-hosted licence on app.joobq.io,
  deploy joobqui-selfhosted with Docker Compose, create the first admin, and
  connect your first SDK worker in any of 9 languages.
icon: server
layout:
  title:
    visible: true
  description:
    visible: true
  tableOfContents:
    visible: true
  outline:
    visible: true
  pagination:
    visible: true
---

# Deploy Self-Hosted JoobQUI and Connect Your Workers

This guide takes you from buying a licence to a job completed by a worker of your own. You run three things: the JoobQUI server (`joobqui-selfhosted`), its PostgreSQL database, and your workers. Your Redis holds the queues and workflow runs; JoobQUI reads it, and so do your Crystal workers.

```mermaid
sequenceDiagram
    autonumber
    actor Admin as Your admin
    participant Portal as app.joobq.io
    participant Server as joobqui-selfhosted (your network)
    participant Worker as Your worker (your code)

    Admin->>Portal: Purchase a licence, register the HTTPS origin
    Portal-->>Admin: Smart License Key (jq_lic_...), shown once
    Admin->>Server: Secrets (licence key, SDK token, database, Redis), migrate, start
    Admin->>Server: accounts:create (first admin), sign in at /ui/
    Server->>Portal: Licence heartbeat every 15 minutes
    Worker->>Server: HTTPS long-poll /api/v1/sdk with the SDK token
    Server-->>Worker: Task (job name + JSON payload)
    Worker->>Server: complete / fail
```

## What you need

- An organization **admin** account on the portal, **https://app.joobq.io/ui/**.
- A host with Docker Engine and Docker Compose v2, and a domain name pointing at it (`queues.example.com` below).
- Your Redis (version 5 or newer; `noeviction` or a `volatile-*` policy). The Compose file can also start one for a trial (profile `redis`).
- A checkout of the joobqui repository at the release you deploy: it has the Compose file (`deploy/`), the SDKs (`sdks/`) and the example worker.

---

{% stepper %}
{% step %}
### Buy a licence and get your licence key

1. Sign in to **https://app.joobq.io/ui/** and open **Self-Hosted License & Deployments**.
2. Pick a tier and click **Purchase _tier_ license**. Payment is a Stripe-hosted checkout; the page shows **Paid license active** once Stripe confirms it.
3. Under **Register a self-hosted deployment**, enter the **Deployment HTTPS origin** exactly as people will reach the console (`https://queues.example.com`: no path, no trailing slash) and a **Deployment label**, then click **Register deployment & mint Smart License Key**.
4. Click **Copy Smart License Key** and save the key (`jq_lic_...`) in your secret store.

{% hint style="warning" %}
The key is shown **once**. If you lose it, use **Rotate key** on the deployment's row: that mints a new key. Put it in `secrets/joobqui_license` and restart the server.
{% endhint %}
{% endstep %}

{% step %}
### Create the secret files

From the root of the joobqui checkout, create `secrets/` (the Compose file reads `../secrets/` relative to `deploy/`). The container runs as UID `10001`, so the files must be readable by it:

{% code title="Create the secrets" lineNumbers="true" %}
```sh
mkdir -p secrets && chmod 700 secrets

# 1. The licence key from the portal
printf "%s" "jq_lic_paste-your-key-here" > secrets/joobqui_license

# 2. The SDK token every worker and producer sends (at least 32 random characters)
openssl rand -hex 32 > secrets/selfhosted_sdk_token

# 3. The session secret (signs and encrypts the console's cookies)
openssl rand -hex 32 > secrets/selfhosted_session_secret

# 4. PostgreSQL for the console's accounts and audit trail (the Compose file starts it)
openssl rand -hex 24 > secrets/selfhosted_postgres_password
printf "postgres://joobqui:%s@postgres:5432/joobqui" "$(cat secrets/selfhosted_postgres_password)" > secrets/selfhosted_database_url

# 5. Your Redis: rediss:// for TLS. For a trial with the bundled Redis (profile redis): redis://redis:6379/0
printf "%s" "rediss://default:your-redis-password@redis.internal:6379/0" > secrets/selfhosted_redis_url

chmod 444 secrets/*
```
{% endcode %}

Then create `deploy/.env` with the values Compose fills in:

{% code title="deploy/.env" lineNumbers="true" %}
```dotenv
# The licensed self-hosted image of your release (published as ghcr.io/azutoolkit/joobqui-selfhosted:<tag>)
JOOBQUI_SELF_HOSTED_IMAGE=ghcr.io/azutoolkit/joobqui-selfhosted:v0.1.0
JOOBQUI_SELF_HOSTED_PUBLIC_ORIGIN=https://queues.example.com
JOOBQUI_SELF_HOSTED_DOMAIN=queues.example.com
# Only if your jobs have sealed fields: the same id:key entries on every process that seals or opens them
# JOOBQUI_PAYLOAD_KEYS=k1:base64-of-32-bytes
```
{% endcode %}

`deploy/selfhosted.env.example` lists every other setting the server reads (mail, single sign-on, retention, ...). Add the ones you need to the `environment:` block of `deploy/selfhosted.compose.yml`.
{% endstep %}

{% step %}
### Run the migrations and start the server

{% code title="Start the stack" %}
```sh
docker compose -f deploy/selfhosted.compose.yml --env-file deploy/.env run --rm migrate
docker compose -f deploy/selfhosted.compose.yml --env-file deploy/.env --profile https up -d
```
{% endcode %}

Add `--profile redis` to both commands if you use the bundled Redis. The `https` profile starts Caddy in front of the server; it obtains the certificate for `JOOBQUI_SELF_HOSTED_DOMAIN` from Let's Encrypt, so ports 80 and 443 must be reachable from the internet. Behind your own load balancer, leave the profile out and send its traffic to the `app` service's port 4000.

Check the server:

{% code title="Check" %}
```sh
docker compose -f deploy/selfhosted.compose.yml --env-file deploy/.env ps        # app: healthy
docker compose -f deploy/selfhosted.compose.yml --env-file deploy/.env exec app ./joobqui license:status
docker compose -f deploy/selfhosted.compose.yml --env-file deploy/.env exec app ./joobqui doctor
```
{% endcode %}

`license:status` prints the tier, the seats and `"eligible": true`; `doctor` prints `"status": "ok"` when the database, Redis, the session secret and the licence are all usable.
{% endstep %}

{% step %}
### Create the first admin and sign in

Sign-up is closed by default. Create the first account from the command line; the first account is an admin:

{% code title="First admin" %}
```sh
docker compose -f deploy/selfhosted.compose.yml --env-file deploy/.env exec app \
  ./joobqui accounts:create admin@example.com admin
```
{% endcode %}

It asks for the password twice (or reads `JOOBQUI_ACCOUNT_PASSWORD`). Then open **https://queues.example.com/ui/** and sign in with that email and password. Invite the rest of your team from the **Access** page, or with `./joobqui invites:create`.
{% endstep %}

{% step %}
### Connect your first worker

A worker is your own process: it registers job and workflow handlers and polls the server over HTTPS. Give it two values:

{% code title="Worker environment" %}
```sh
export JOOBQ_GATEWAY_URL=https://queues.example.com     # your deployment's origin
export JOOBQUI_SDK_TOKEN=$(cat secrets/selfhosted_sdk_token)
```
{% endcode %}

Add the SDK to your project, then use the job and worker from the [Quick Start](../tutorials/01-first-10-minutes.md) (steps "Define a Background Job" and "Configure and Start Your Worker"): they define `WelcomeEmailJob` on the `emails` queue.

{% tabs %}
{% tab title="💎 Crystal" %}
Crystal workers use the JoobQ shards and talk to your Redis directly, not to the SDK gateway:

{% code title="shard.yml" %}
```yaml
dependencies:
  joobq:
    github: azutoolkit/joobq
```
{% endcode %}

{% code title="terminal" %}
```sh
shards install
export REDIS_URL=rediss://default:your-redis-password@redis.internal:6379/0   # the same Redis as the server
# export JOOBQUI_PAYLOAD_KEYS=...   the server's keys, if your jobs have encrypted_property fields
crystal run src/worker.cr
```
{% endcode %}
{% endtab %}

{% tab title="🐍 Python" %}
{% code title="terminal" %}
```sh
mkdir -p vendor/joobq-sdk/python
cp -r joobqui/sdks/python/joobq vendor/joobq-sdk/python/
export PYTHONPATH=vendor/joobq-sdk/python
python3 worker.py
```
{% endcode %}
{% endtab %}

{% tab title="🟦 TypeScript" %}
{% code title="terminal" %}
```sh
mkdir -p vendor/joobq-sdk/typescript
cp joobqui/sdks/typescript/src/index.ts vendor/joobq-sdk/typescript/
node src/worker.ts    # Node 22.18+ runs .ts files directly
```
{% endcode %}
{% endtab %}

{% tab title="💎 Ruby" %}
{% code title="terminal" %}
```sh
mkdir -p vendor/joobq-sdk/ruby
cp -r joobqui/sdks/ruby/lib vendor/joobq-sdk/ruby/
ruby worker.rb
```
{% endcode %}
{% endtab %}

{% tab title="🐹 Go" %}
{% code title="go.mod" %}
```text
require github.com/azutoolkit/joobq-sdk-go v0.1.0

replace github.com/azutoolkit/joobq-sdk-go => ./vendor/joobq-sdk/go
```
{% endcode %}

{% code title="terminal" %}
```sh
cp -r joobqui/sdks/go vendor/joobq-sdk/go
go run .
```
{% endcode %}
{% endtab %}

{% tab title="🦀 Rust" %}
{% code title="Cargo.toml" %}
```toml
[dependencies]
joobq = { path = "vendor/joobq-sdk/rust" }
```
{% endcode %}

{% code title="terminal" %}
```sh
cp -r joobqui/sdks/rust vendor/joobq-sdk/rust
cargo run --release
```
{% endcode %}
{% endtab %}

{% tab title="☕ Java" %}
{% code title="terminal" %}
```sh
mkdir -p vendor/joobq-sdk/java
cp -r joobqui/sdks/java/src vendor/joobq-sdk/java/
javac -d out $(find vendor/joobq-sdk/java/src/main/java src/main/java -name '*.java')
java -cp out com.acme.Worker
```
{% endcode %}
{% endtab %}

{% tab title="🐘 PHP" %}
{% code title="terminal" %}
```sh
mkdir -p vendor/joobq-sdk/php
cp -r joobqui/sdks/php/src vendor/joobq-sdk/php/
php worker.php     # PHP 8.1+
```
{% endcode %}

With ext-pcntl and ext-posix, PHP runs `concurrency` forked worker processes; without them it runs one task at a time. (The forked pool needs #39, `claude/sdk-queries-blueprints`; before it, PHP runs one task at a time.)
{% endtab %}

{% tab title="🟣 .NET" %}
{% code title="terminal" %}
```sh
# SDK-style projects compile every .cs file under the project folder
mkdir -p vendor/joobq-sdk/dotnet
cp joobqui/sdks/dotnet/JoobQClient.cs vendor/joobq-sdk/dotnet/
dotnet run
```
{% endcode %}
{% endtab %}
{% endtabs %}

Run the worker as its own long-lived process (a container, a systemd unit, a Kubernetes Deployment) next to your application, not inside a web request. To handle more work, run more worker processes; on SIGTERM a worker finishes the tasks it holds before it exits. Your handlers run in that process, with your application's container in `ctx.app`: [How Workers Run Your Code](../explanation/how-workers-run-your-code.md) explains what that means for retries, workflow changes and payloads.

{% hint style="info" %}
**Try it without writing code.** The Compose file's `worker` profile runs the Python example worker (`examples/polyglot-demo/python`) against the server, with the SDK token from `secrets/`:
`docker compose -f deploy/selfhosted.compose.yml --env-file deploy/.env --profile worker up -d worker`
It serves the `billing-python` queue; use it as a template for your own worker's container.
{% endhint %}
{% endstep %}

{% step %}
### Check the worker and run a job

Open **Workers** in the console: your worker is listed with its language, queues and last heartbeat. Then enqueue a job with the SDK token, as your application will:

{% code title="Enqueue a job" %}
```sh
curl -sS -X POST "$JOOBQ_GATEWAY_URL/api/v1/sdk/jobs" \
  -H "Authorization: Bearer $JOOBQUI_SDK_TOKEN" -H "Content-Type: application/json" \
  -d '{"queue": "emails", "job_type": "WelcomeEmailJob", "payload": {"recipient": "ada@example.com", "customer_name": "Ada"}}'
```
{% endcode %}

The answer carries the job's `jid`. Within a second the worker's log shows the delivery and the `emails` queue's completed count on **Queues** goes up. (With the example worker, use `"queue": "billing-python", "job_type": "FraudRiskAssessmentJob", "payload": {"amount_cents": 4900, "country": "US", "chain_downstream": false}`.)
{% endstep %}
{% endstepper %}

---

## Run more instances

To serve more workers or more console users, run more `joobqui-selfhosted` instances behind the load balancer. Every instance shares its state through Redis and PostgreSQL: sessions are signed cookies, SDK leases and waits are claimed atomically in Redis by whichever instance gets there first, and the jobs that must run once (alert notifications, retention) take a leader lease. You do not need sticky sessions for sign-in, the API or workers.

{% code title="Three instances behind Caddy" %}
```sh
JOOBQUI_SELF_HOSTED_REPLICAS=3 docker compose -f deploy/selfhosted.compose.yml --env-file deploy/.env --profile https up -d
```
{% endcode %}

Caddy (`deploy/Caddyfile.selfhosted`) sends requests round robin to every replica and checks `/joobq/health/check`. Keep in mind:

- **Database connections:** each instance opens up to `JOOBQUI_DB_POOL_SIZE` connections (20 by default). Keep instances × pool size under PostgreSQL's `max_connections`.
- **Per instance:** alert state (an acknowledgement sent to another instance answers `404`), the console's telemetry charts and the request metrics. See "Several instances" in `OPERATIONS.md`.
- **Throughput:** `bench/BASELINE.md` has measured numbers for the SDK gateway (Python and Go workers, one and two instances) next to Crystal workers on Redis, taken on one shared 4-core machine, so indicative only. Through the gateway a job took 26-28 ms from enqueue to completion at p50 and about 53 ms at p99. With 8 tasks at once, a Python worker process completed about 165 no-op jobs per second (more processes scale it), a Go process about 2,300, a Crystal process on Redis about 6,500. For more throughput run more worker processes first, then more instances on more machines.

---

## When the licence lapses

The console and `/api/v1` answer `402 paid_license_required` while the licence is not paid or the deployment is disabled in the portal. **The SDK gateway (`/api/v1/sdk/*`) keeps serving, so your workers and producers keep running jobs and workflows.** Renew in the portal, then run `./joobqui license:refresh` (or wait up to 15 minutes for the next heartbeat). A portal that cannot be reached does not end a paid period.

---

## Troubleshooting

| What you see | Why | What to do |
| :--- | :--- | :--- |
| A worker or producer gets `503 sdk_token_not_configured` | The server has no `JOOBQUI_SDK_TOKEN` | Create `secrets/selfhosted_sdk_token` and restart `app` |
| `401 sdk_token_required` | The worker sends no token, or not the server's | Set the worker's `JOOBQUI_SDK_TOKEN` to the content of `secrets/selfhosted_sdk_token` (no newline added) |
| The console and `/api/v1` answer `402 paid_license_required` | The licence is unpaid, expired or the deployment is disabled | `./joobqui license:status`; renew or re-enable it in the portal, then `./joobqui license:refresh` |
| The server exits with `ERROR: the license configuration is not usable (invalid_license_configuration)` | The key is not a complete `jq_lic_...` key | Copy the key again (no spaces or line breaks inside), or rotate it in the portal |
| `... (ambiguous_license_configuration)` | Both `JOOBQUI_LICENSE` and `JOOBQUI_LICENSE_FILE` are set | Keep one |
| `... (unreadable_license_secret)` or `Cannot read JOOBQUI_LICENSE_FILE.` | The secret file is missing or not readable by UID 10001 | Check `secrets/joobqui_license` exists and is mode 444 |
| `... (missing_joobqui_saas_issuer)` | No licence key was found at all | Set `JOOBQUI_LICENSE_FILE` (the Compose file does) |
| `ERROR: JOOBQUI_SDK_TOKEN is too weak for production` | The token is shorter than 32 characters | `openssl rand -hex 32 > secrets/selfhosted_sdk_token` |
| `ERROR: JOOBQUI_LICENSE_DEV_BYPASS is on` | The development bypass is set in production | Remove it |
| The server exits after a minute naming PostgreSQL or Redis | It could not reach them for `JOOBQUI_BOOT_WAIT_SECONDS` (60 s) | Check `secrets/selfhosted_database_url` / `selfhosted_redis_url` and the network |
| A worker starts but never shows on **Workers** | It cannot reach the server; SDK workers retry quietly (250 ms, doubling up to 5 s) | From the worker's host: `curl -sS "$JOOBQ_GATEWAY_URL/api/v1/sdk/openapi.json" -o /dev/null -w '%{http_code}\n'` must print `200`; then check the token |
| The worker is listed but a job stays queued | No worker serves that queue or job name, or the queue is paused | Compare the job's `queue` and `job_type` with what the worker registers; resume the queue on **Queues** |
