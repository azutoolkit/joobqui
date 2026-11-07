---
description: How SDK and Crystal workers run against a self-hosted server, and how to run several server instances behind a load balancer.
---

# Run workers and more instances

*Self-hosted · JoobQUI*

## SDK workers

An SDK worker is your own process. Give it the server's origin (`JOOBQ_GATEWAY_URL` in the examples) and the SDK token,
register its jobs and workflows, and start it: see [Connect SDK workers](/docs/how-to/connect-your-environment) and
[Install the SDKs](/docs/reference/sdk-installation). It long-polls the gateway over HTTPS and never connects to Redis, so
it needs no inbound port. It registers itself every 10 seconds, which is its heartbeat on the **Workers** page. Run more
processes for more throughput; each runs up to `concurrency` tasks at once.

On SIGTERM or SIGINT a worker stops polling, runs what it holds (also the tasks it had prefetched), sends the outcomes and
deregisters, within 30 seconds by default; what is still unsent then is left to its lease. A lease that is not renewed
expires: the task is queued again with one retry used, and a job with none left goes to the dead letter queue as
`LeaseExpired`. Delivery is at least once, so make handlers idempotent.

## Crystal workers

A Crystal application runs JoobQ's queue workers (`JoobQ.forge`) and JoobQ Pro's workflow `Worker` against the same Redis
as the server. `joobqui-selfhosted --worker` runs the queues of the Crystal job classes the server itself defines and the
schedule runner; it serves no HTTP. The web process runs the schedule runner too, and a tick is claimed in Redis, so a
schedule never fires twice.

{% hint style="warning" %}
Every process that conducts joobq-pro workflows on the same Redis, Crystal workers included, must run **joobq-pro 0.4.1
or later**: an older engine ignores a blueprint's task queue and would send SDK steps to Crystal workers.
{% endhint %}

## Several server instances

Run more `joobqui-selfhosted` instances behind a load balancer (`JOOBQUI_SELF_HOSTED_REPLICAS` in the Compose file); SDK
workers can poll any of them and no sticky sessions are needed. Work that must run once takes a lease in Redis:

| Lease | The holder |
| --- | --- |
| `joobqui:lease:alerts` | sends alert notifications (every instance evaluates the rules) |
| `joobqui:lease:retention` | purges the audit log, once a day |
| `joobqui:retention:lease` | purges dead letters and prunes finished workflows, one pass at a time |
| `joobq_pro:wf:sched:leader` | fires workflow schedules (a workflow `Worker`, or a web process with `JOOBQUI_WORKFLOW_SCHEDULER=true`) |

A holder that dies is replaced within 30 seconds; an orderly shutdown hands the lease over at once. Alert state (an
acknowledgement sent to another instance answers `404`), the console's telemetry charts and the request metrics are per
instance. Each instance opens up to `JOOBQUI_DB_POOL_SIZE` PostgreSQL connections (20 by default): keep instances × pool
size under PostgreSQL's `max_connections`.
