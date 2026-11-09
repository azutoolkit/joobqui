# Workers and instances

## SDK workers

An SDK worker is your own process. Give it the server's origin (`JOOBQ_GATEWAY_URL` in the examples) and the SDK token,
register its jobs and workflows, and start it: see [SDKs: install and connect](/develop/). It long-polls the gateway over
HTTPS and never holds the Redis credentials or the payload sealing keys. It registers itself every 10
seconds, which is its heartbeat on the **Workers** page. Run more processes for more throughput; each runs up to
`concurrency` tasks at once.

On SIGTERM or SIGINT a worker stops polling, runs what it holds (also the tasks it had prefetched), sends the outcomes and
deregisters, within 30 seconds by default (`drain_timeout`); what is still unsent then is left to its lease. A lease that
is not renewed expires: the task is queued again with one retry used, and a job with none left goes to the dead letter
queue as `LeaseExpired`. Delivery is at least once.

<Screenshot name="workers" alt="The console's Workers page: one card per worker node with its team, service, process id, version, uptime, fibers in use, CPU, memory and queues." caption="The Workers page: every registered worker and what it serves (mock data)." />

## Crystal workers

A Crystal application runs JoobQ's queue workers (`JoobQ.forge`) and JoobQ Pro's workflow `Worker` against the same Redis.
`joobqui-selfhosted --worker` runs the queues of the Crystal job classes the server itself defines and the schedule runner;
it serves no HTTP. The first worker to claim a schedule's tick in Redis enqueues it, so more workers never double a job.
A `--worker` gets its configuration, licence included, in one of two ways: with a join token (the usual way, from
anywhere), or by sharing the web process's `/data` volume.

### Join tokens

In the console open **Settings → Workers**, name a token, choose its lifetime (1 to 365 days, 90 by default, or
**Never expires**) and copy the command it shows. The token is shown once; the server keeps only its SHA-256.

The command passes the token in `JOOBQUI_JOIN_TOKEN`. To keep it out of `docker inspect`, save it in a file readable by
the image's user (UID 10001) and mount that instead:

```sh
# The image your server runs: the same one, at the same release tag (the default is :latest).
JOOBQUI_SELF_HOSTED_IMAGE=ghcr.io/azutoolkit/joobqui-selfhosted:latest
docker run -d --name joobq-worker --restart unless-stopped --no-healthcheck \
  -v "$PWD/join_token:/run/secrets/joobqui_join_token:ro" \
  -e JOOBQUI_URL=https://jobs.example.com \
  -e JOOBQUI_JOIN_TOKEN_FILE=/run/secrets/joobqui_join_token \
  "$JOOBQUI_SELF_HOSTED_IMAGE" ./joobqui-selfhosted --worker
```

A worker serves no HTTP, so `--no-healthcheck` turns off the image's health check (made for the web process), which
would otherwise mark the container unhealthy. The Compose file has the same as its `join-worker` profile, with the
token in `secrets/selfhosted_join_token`. The worker needs nothing else: no data volume, no
`DATABASE_URL`, no `SESSION_SECRET`. It must reach the same Redis as the server, with the address the server uses or one
you set on the worker: a worker on another host needs a Redis reachable from there, which the bundled one (on the
Compose file's internal network) is not. Before anything reads its
configuration it fetches `GET /api/v1/worker-join/config` from the server, which sends the Redis connection, the job
payload keys, the settings a worker reads (pool sizes, start-up wait, plaintext payloads), the licence's signed part and
the deployment's JoobQ Pro key. It never sends `SESSION_SECRET`, `JOOBQUI_SECRETS_KEY`, `DATABASE_URL`, the bootstrap
or installation key, or the licence's check-in secret. The worker verifies the licence against the keys built into the
binary, and the Pro key must belong to that licence, as for any other process.

- **Your environment wins**: a variable set on the worker (a `REDIS_HOST` that reaches Redis from there, say) is never
  replaced by the server's value. A path on the server's host is not sent: a worker that needs `REDIS_CA_FILE` sets it
  itself, with a file on its own host. A `REDIS_URL` is sent as it is, so a `unix://` socket path must exist on the
  worker's host too (set `REDIS_URL` or `REDIS_HOST` on the worker otherwise).
- **It follows the server**: every minute it asks again (`If-None-Match`). A new Pro key or a renewed licence applies in
  place; any other change (a setting saved in the console, new payload keys) drains the worker and starts it again.
  It acts only once the server has said the same thing three times in a row (asked every 10 seconds while it counts),
  so several server instances behind a load balancer in the middle of a rollout, or a proxy that answers 401 for a
  moment, do not restart or stop workers. A worker also runs at least 5 minutes before a change restarts it.
- **Revoking stops it**: within about a minute and a half (longer if many workers share one address) the worker logs `JOIN TOKEN REVOKED`, finishes its running
  jobs (workflow workers first, then the queues, as on SIGTERM) and exits with status 1. It cannot start again with
  that token.
- **HTTPS only**: `JOOBQUI_URL` must be `https://` (`http://` only to the same host). Behind a TLS proxy, set
  `JOOBQUI_CLIENT_IP_HEADER` so the server knows the proxy (see
  [Configuration](/reference/configuration)); without it the server refuses the token as if it came over plain HTTP.
- **Failures are uniform**: an unknown, revoked, expired or malformed token gets the same `401 invalid_join_token`, and
  repeated failures from one address are slowed down. A token that works is not refused for another worker's failures.
  Requests from one address are also capped, with room for normal fleets: keep fewer than 50 workers behind one
  address. Over the cap the server answers `429` and the worker waits as told, so a flood of requests from the
  workers' own address (a broken worker, another program) can delay their refreshes, a revocation included.
- While the server cannot be reached the worker keeps running with what it has and tries again. At start it waits up to
  `JOOBQUI_BOOT_WAIT_SECONDS` (60) for the server.
- A lapsed licence does not stop joined workers: Core keeps running. Pro follows the Pro key the server sends, as on
  the server: the licence only says whose key it must be, and once the server can no longer renew the key (the
  licence lapsed, or no check-in for 7 days) the key expires and Pro switches off.

**Treat a join token like the Redis password and the payload keys**, since it hands out both. Creating and revoking
tokens is audited (`worker_join.create`, `worker_join.revoke`, critical), as are a token's first use and every refused
use of a known token (at most once an hour per token). After revoking a token that leaked, change the Redis password and rotate the payload keys: whoever
held it could have fetched them.

At most 50 tokens are active at once; the list shows them all, then the 200 most recently revoked or expired. One token can serve many workers; make one per group of workers you want to be
able to cut off together.

### Sharing the data volume

A `--worker` on the same host (or with the same volume mounted) can instead run with the web process's `/data` volume
and environment: it reads the saved settings, licence included. The web process keeps the deployment's current Pro key
in Redis and each such worker reads it from there: within a minute while it has no key yet, then every 15 minutes, so a
first key, renewals and revocations reach running workers without a restart. A worker without the saved licence, or
with another deployment's, runs Core only; a Pro key set by hand in `JOOBQ_PRO_LICENSE` is used only if it belongs to
the licence (see [Licence and Pro key](/operate/licence#the-joobq-pro-key)).

**Every process that conducts joobq-pro workflows on the same Redis must run joobq-pro 0.4.1 or later**, Crystal workers
included: an older engine ignores the task queue and would send SDK steps to Crystal workers.

## Several server instances

Run more `joobqui-selfhosted` instances behind a load balancer (`JOOBQUI_SELF_HOSTED_REPLICAS` in the Compose file); SDK
workers can poll any of them and no sticky sessions are needed (leases, waits and delayed jobs are in Redis). Work that
must run once is done by one instance at a time, which holds a lease in Redis:

| Work | Done by |
|---|---|
| Sending alert notifications | one instance (every instance evaluates the rules) |
| Purging the audit log | one instance, once a day |
| Purging dead letters and pruning finished workflows | one instance per pass, one pass at a time |
| Firing workflow schedules | one process: a workflow `Worker`, or a web process with `JOOBQUI_WORKFLOW_SCHEDULER=true` |

A holder that dies is replaced within 30 seconds; an orderly shutdown hands the lease over at once. What stays per instance: alert state (what is firing, who acknowledged
it: an acknowledgement sent to another instance answers `404`), the console's telemetry history and the request metrics;
if that matters, send console traffic to one instance. Each instance opens up
to `JOOBQUI_DB_POOL_SIZE` PostgreSQL connections (20 by default): keep instances x pool size under `max_connections`.
