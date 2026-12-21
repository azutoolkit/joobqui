# Scale the server

The server keeps nothing that matters in its own memory: sessions are signed cookies, and queues, leases, waits and
accounts are in Redis and PostgreSQL. So it scales by running more instances behind a load balancer, with no sticky
sessions. This page is how; [Capacity](./capacity.md) is how many, and what to size beside them.

```mermaid
flowchart TB
  lb["Load balancer<br/>no sticky sessions"] --> i1["Instance 1"] & i2["Instance 2"] & i3["Instance 3"]
  i1 & i2 & i3 --> redis[("Redis<br/>queues · leases · run-once locks")]
  i1 & i2 & i3 --> pg[("PostgreSQL<br/>accounts · audit · settings")]
  i1 & i2 & i3 -.- data[("One /data volume<br/>connections · secrets")]
  redis -. "alerts lease" .-> i2
```

<p class="diagram-caption">Every instance answers every request. Work that must run once is done by the instance that
holds its lease in Redis, here instance 2 for alert notifications.</p>

## When to add an instance

- **For availability.** Two instances let you replace one without an outage, and survive one dying.
- **For gateway throughput.** SDK workers and producers make HTTP calls to the server. Add an instance when the
  instances are out of CPU while Redis is not. Measure first: more worker processes are usually the cheaper step
  ([Scale workers](../../workers/scale.md)).

More instances do not make Redis faster. If Redis is the limit, see [Capacity](./capacity.md#redis).

## Add instances

Every instance needs the same three things:

1. **The same `/data` volume.** It holds the connections and the generated secrets: see
   [Several instances of one server](#several-instances-of-one-server).
2. **The same PostgreSQL and Redis.**
3. **A load balancer in front** that checks `GET /readyz` and overwrites the client address header: see
   [TLS and proxies](../deploy/proxy.md).

In the Compose file that is one line in `deploy/.env`, once setup is finished:

```sh
JOOBQUI_SELF_HOSTED_REPLICAS=3
```

Elsewhere, start more containers with the volume mounted. Instances that start together do not race: the first takes
the migration lock in PostgreSQL and the others wait for it.

## Several instances of one server

Replicas and blue/green deploys of one server must use the same secrets. The setup page generates three and keeps
them in `/data`, so the simplest way is one volume mounted in every instance. A second volume would get secrets of
its own, and the instances would disagree:

| Secret | With different values per instance |
|---|---|
| `SESSION_SECRET` | A session made by one instance is refused by the others: people are signed out as the load balancer moves them |
| `JOOBQUI_SECRETS_KEY` | Notification channels, second factors and secret settings sealed by one instance cannot be opened by another |
| `JOOBQUI_PAYLOAD_KEYS` | A job field sealed through one instance cannot be opened through another |

Where a shared volume is not possible, give every instance the same three values in its environment, with the
connections: the environment wins over what is saved in `/data`. Keep those values yourself: see
[Secrets](../secrets.md).

There is no limit on the number of instances.

## What runs once

Some work must not be done twice. One instance at a time does it, holding a lease in Redis:

| Work | Done by |
|---|---|
| Sending alert notifications | one instance (every instance evaluates the rules) |
| Purging the audit log | one instance, once a day |
| Purging dead letters and pruning finished workflows | one instance per pass, one pass at a time |
| Firing job schedules | whichever instance claims the tick first; a tick is never fired twice |
| Firing workflow schedules | one instance among those with `JOOBQUI_WORKFLOW_SCHEDULER=true` |

A holder that dies is replaced within 30 seconds. An orderly shutdown (SIGTERM) hands its leases over at once, which
is why a rolling replacement loses nothing. `JOOBQUI_ALERT_NOTIFICATIONS=off` keeps an instance from sending alerts.

## What stays per instance

- **Alert state**: what is firing and who acknowledged it. An acknowledgement sent to another instance answers `404`.
- **The console's telemetry history** and **the request metrics** (`joobqui_api_requests_total`).
- **The workflow archive**, if you use one: it is a directory on the instance that ran the retention pass. Mount shared
  storage or run retention on one instance: see [Backups and retention](../retention.md#the-workflow-archive).

If the first two matter to you, send console traffic to one instance and let workers use them all. Scrape `/metrics`
on every instance.

## Check it worked

```text
sum(joobqui_leader{role="alerts"})    # exactly 1 across all instances
count(joobqui_build_info)             # the number of instances you expect
```

Stop one instance with SIGTERM: the sum stays 1, and workers keep polling the others.
