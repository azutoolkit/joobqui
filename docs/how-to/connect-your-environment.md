---
description: >-
  Run a worker written in Python, TypeScript, Ruby, Go, Rust, Java, PHP or
  .NET against your self-hosted JoobQUI's SDK gateway.
icon: plug
---

# Connect SDK workers

*How-to · JoobQUI*

## Prerequisites

- A self-hosted JoobQUI reachable over HTTPS from the worker, with `JOOBQUI_SDK_TOKEN` set on the server (in production the server refuses one shorter than 32 characters; use `openssl rand -hex 32`).
- The SDK for your language, from `sdks/<language>` in the joobqui repository at your release; see [Install the SDKs](https://joobq-website.onrender.com/docs/reference/sdk-installation) (registry packages: **Roadmap**).

## Steps

1. Give the worker the server's origin and the same SDK token as the server:

   ```sh
   export JOOBQ_GATEWAY_URL=https://queues.example.com
   export JOOBQUI_SDK_TOKEN=...   # the server's JOOBQUI_SDK_TOKEN
   ```

2. Define the job, register it on a worker for its queue, and start the worker. In Python:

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

3. Run the worker under your process supervisor. On SIGTERM it stops polling and lets running tasks finish before it exits.

## Verify

Output of the Python worker above (`PYTHONPATH=sdks/python python3 invoice_worker.py`) against a local self-hosted JoobQUI:

```
{'jid': 'b4e44fa7-4e58-4012-8716-56635f4d6b20', 'queue': 'invoices', 'status': 'enqueued'}
Sent invoice 1001 (attempt 1)
```

- The console's **Workers** page lists the worker (`billing-1`) with its language and queues.
- A `401` with `sdk_token_required` means the token differs from the server's; a `503` with `sdk_token_not_configured` means the server has no `JOOBQUI_SDK_TOKEN`.

## See also

- [Polyglot SDKs and the gateway](../explanation/how-workers-run-your-code.md): leases, retries and checkpoints.
- [Worker SDKs](../reference/worker-sdk.md): every SDK's API.
