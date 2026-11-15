# Deploy a worker

A worker is your own program, in your own image, with the SDK copied into it. It needs two values and one open
route: the server's address, the SDK token, and outbound HTTPS to the server.

## What it needs

| What | Value |
|---|---|
| The server's address | Its public origin, `https://jobs.example.com`. The examples read it from `JOOBQ_GATEWAY_URL`. |
| The SDK token | The value saved in **Settings → Security** on the server. The examples read it from `JOOBQ_SDK_TOKEN`. |
| Network | Outbound HTTPS to the server. Nothing connects to the worker; it needs no open port. |

It needs no Redis address, no database, no payload keys and no licence: the server holds all of them. Fields a job
marks as sealed travel in plain text between the worker and the server, which is one more reason to use HTTPS.

## 1. Set the SDK token on the server

Once, as an admin: **Settings → Security → SDK gateway token**, 32 characters or more (`openssl rand -hex 32`). Until
it is set the gateway answers `503 sdk_token_not_configured`.

## 2. Write the worker

Copy the SDK into your project, register your jobs and workflows, and start the worker. Connecting and starting, in each
language:

<!--@include: ../snippets/worker.md-->

The samples are the workers of the SDK test suite, so they carry its names: choose a worker id and queues of your own, and
leave out the line marked `test suite only`.

How to reference the SDK, and what a worker does on the wire, is in [SDKs: install and connect](/develop/).

A worker that registers jobs is a **queue worker**; one that registers workflows is a **workflow worker** and needs a
JoobQ Pro key on the server. One program can be both: see
[Queue workers and workflow workers](./index.md#queue-workers-and-workflow-workers).

## 3. Run it as a service

Package it like any other long-running process of yours. Three rules:

- **Pass the token as a secret**, not in the image and not in a command line.
- **Stop it with SIGTERM and wait.** It finishes what it holds within 30 seconds by default (`drain_timeout`); give
  the platform a stop timeout above that (the Compose file below allows 40).
- **Let the platform restart it.** While the server cannot be reached the worker waits and retries by itself (250 ms,
  doubling up to 5 seconds); it does not exit.

A worker has no HTTP listener, so it has no HTTP health check: watch the process, and the console's **Workers** page.

With Docker Compose, that is one short file of your own, on any host that reaches the server. Save it as
`worker.compose.yml` and name your image in it:

```yaml
services:
  worker:
    image: registry.example.com/acme/worker:1.0.0   # your image: your program with the SDK in it
    environment:
      JOOBQ_GATEWAY_URL: https://jobs.example.com    # the server's public address
      JOOBQ_SDK_TOKEN: ${JOOBQ_SDK_TOKEN:?set it in worker.env}
    read_only: true
    tmpfs: ['/tmp:size=16m,noexec,nosuid']
    cap_drop: [ALL]
    security_opt: [no-new-privileges:true]
    init: true
    stop_grace_period: 40s
    restart: unless-stopped
```

The token goes in a file beside it that only you can read, and Compose hands it to the container:

```sh
(umask 077 && echo "JOOBQ_SDK_TOKEN=<the token saved in Settings → Security>" > worker.env)
docker compose -f worker.compose.yml --env-file worker.env up -d
```

The container runs with a read-only file system, no Linux capabilities and a small `/tmp`; if your program writes
anywhere else, mount a volume there. It publishes no port, because nothing connects to a worker. To run more of them,
add `--scale worker=3` and give each process a worker id of its own, for example one that ends in the container's host
name.

## Check it worked

1. The worker shows on the console's **Workers** page within a few seconds, with its queues. It registers again every
   10 seconds: that is its heartbeat.
2. From the worker's host, the server answers:

   ```sh
   curl -sS "$JOOBQ_GATEWAY_URL/api/v1/sdk/openapi.json" -o /dev/null -w '%{http_code}\n'   # 200
   ```

3. Enqueue a job of a type the worker registered, and watch it complete on the **Jobs** page.

4. For a workflow worker: start a run of one of its workflows and watch it complete on the **Workflows** page.

If it does not: [Worker troubleshooting](/troubleshooting/workers).

## Next

- More throughput: [Scale workers](./scale.md).
- Deploying new code without losing work: [Manage workers](./manage.md).
