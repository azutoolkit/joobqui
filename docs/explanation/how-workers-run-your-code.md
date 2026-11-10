---
description: >-
  How workers in Python, TypeScript, Ruby, Go, Rust, Java, PHP and .NET run
  JoobQ jobs and workflows through JoobQUI's SDK gateway, and what that means
  for the code you write.
icon: gears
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

# Polyglot SDKs and the gateway

*Explanation · JoobQUI*

Crystal workers talk to Redis directly; workers in the eight other languages talk to JoobQUI's SDK gateway (`/api/v1/sdk/*`) over HTTPS, and the gateway applies JoobQ's rules for them. Your handler code runs in your own process with your own dependencies, and never holds Redis credentials.

## When to use it

- **A Python service owns the billing logic.** It runs `send-invoice-email` jobs that a Crystal app enqueues, or enqueues them itself.
- **Workers in a private network.** An SDK worker only opens outbound HTTPS connections, so it runs behind NAT without an inbound rule.
- **One set of rules for every language.** Retries, dead letters, leases, delayed jobs and durable waits are implemented once, in the gateway.

## How it works

```mermaid
sequenceDiagram
  participant P as Producer (any SDK)
  participant G as JoobQUI SDK gateway
  participant R as Redis
  participant W as SDK worker
  P->>G: POST /api/v1/sdk/jobs (Bearer JOOBQUI_SDK_TOKEN)
  G->>R: push the job
  W->>G: POST /api/v1/sdk/tasks/poll (long poll)
  G-->>W: task with a lease (30 s by default)
  W->>G: POST /api/v1/sdk/tasks/heartbeat (Python SDK: every third of the lease)
  W->>G: POST /api/v1/sdk/tasks/ack (up to 100 outcomes per call)
  G->>R: settle: done, retry or dead letter
```

A task is leased to one worker at a time. If the worker stops renewing the lease, the gateway puts the job back on its queue using one retry; with none left, it is dead-lettered with the error type `LeaseExpired`. A handler can therefore run more than once for one job: make it idempotent.

### Your application, headless

A worker is your application started in worker mode, the way Sidekiq runs a Rails app: boot the application as it boots for a web request (configuration, database pools, clients), then start the worker in a process of its own, without the web server. Handlers use the application's own singletons and dependency injection; the SDK hands them no application object. What it hands them is the job's request context (`ctx.context`: `tenant_id`, `request_id`, `traceparent`, ...), the counterpart of Rails' `CurrentAttributes`, which Sidekiq can carry with a job (opt-in in Sidekiq 7), so a handler looks up what differs per tenant there. Work it starts through its context (`ctx.enqueue*`, `ctx.start*`) carries that context on.

## Example

A Python worker that enqueues one job and runs it, from `sdks/python` in the joobqui repository (registry packages are **Roadmap**):

```python
import os, threading
from joobq import JoobQClient, JoobQWorker, job

client = JoobQClient(os.environ["JOOBQ_GATEWAY_URL"], os.environ["JOOBQUI_SDK_TOKEN"])

@job("send-invoice-email", queue="invoices")
def send_invoice_email(payload, ctx):
    print(f"Sent invoice {payload['invoice_id']} (attempt {ctx.task.attempt})", flush=True)

print(send_invoice_email.enqueue(client, {"invoice_id": 1001}), flush=True)
worker = JoobQWorker(client, "billing-1", ["invoices"]).register_job(send_invoice_email)
threading.Timer(3.0, worker.stop).start()
worker.start(install_signal_handlers=False)
```

Output of `PYTHONPATH=sdks/python JOOBQ_GATEWAY_URL=http://127.0.0.1:4810 JOOBQUI_SDK_TOKEN=... python3 invoice_worker.py` against a local self-hosted JoobQUI on port 4810:

```
{'jid': 'b4e44fa7-4e58-4012-8716-56635f4d6b20', 'queue': 'invoices', 'status': 'enqueued'}
Sent invoice 1001 (attempt 1)
```

## Options

| Parameter | Type | Default | Description |
| --- | --- | --- | --- |
| `JOOBQUI_SDK_TOKEN` | env (server and worker) | none | The one bearer token for `/api/v1/sdk/*`; it acts as an operator there and nowhere else. Unset: the gateway answers `503`. In production the server refuses one shorter than 32 characters or made of one repeated character |
| gateway URL | client argument | none | The JoobQUI base URL the SDK calls; the example reads it from `JOOBQ_GATEWAY_URL` |
| `lease_ttl_ms` | integer | `30000` | Lease per task, 1,000 to 300,000 ms |
| `timeout_ms` (poll) | integer | `5000` in the Python SDK | How long a poll waits for a task, 0 to 25,000 ms |
| `delay_ms` (enqueue) | integer | `0` | Due `delay_ms` after the gateway receives the call, at most 24 hours |
| `concurrency` | integer | `4` in the Python SDK | Tasks a worker runs at once |
| `drain_timeout_sec` | number | `30` in the Python SDK | On SIGTERM, how long running tasks may finish before the worker stops |

{% hint style="info" %}
**Licence.** The gateway is checked before the licence: if a self-hosted licence lapses, the queue, job, workflow and other operations routes of `/api/v1` (not sign-in, accounts, tokens or `/api/v1/license`) and `/metrics` answer `402 paid_license_required`, but `/api/v1/sdk/*` keeps serving, so your workers keep running jobs.
{% endhint %}

{% hint style="warning" %}
With a JoobQ Pro key, SDK workflows are conducted by the joobq-pro engine on the server: it sends each step to a worker as its own leased task and retries it only if the step declares retries. Each run keeps the blueprint version it started on: a changed blueprint (a new content hash) applies to runs started after a worker registers it.
{% endhint %}

## Next steps

- [Install the SDKs](https://www.joobq.io/docs/reference/sdk-installation): one page with every install command.
- [Worker SDKs](../reference/worker-sdk.md): the SDK reference.
- [Connect your workers and environment](../how-to/connect-your-environment.md): the setup task.
