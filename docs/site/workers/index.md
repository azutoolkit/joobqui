# Workers

A worker is a process that runs your jobs and workflow steps. The server hands out the work and shows it; workers do
it. This section is for the people who deploy and run them; [Develop](/develop/) is how to write the code inside.

A worker is your own program, in Python, TypeScript, Ruby, Go, Rust, Java, PHP or .NET, with the JoobQ SDK in it. It
reaches the server over HTTPS with one token, and never holds the Redis credentials, the payload keys or the licence.

```mermaid
flowchart LR
  app["Your application<br/>enqueues jobs, starts workflows"] -- "HTTPS · SDK token" --> server
  sdk["Workers<br/>your code + the SDK"] -- "HTTPS long poll · SDK token" --> server["JoobQUI server<br/>SDK gateway"]
  server --> redis[("Redis")]
```

<p class="diagram-caption">Workers and producers talk only to the server. Nothing connects to a worker.</p>

## Find your page

<CardGrid>
<Card title="Deploy" link="/workers/deploy" icon="rocket">What a worker needs, the SDK token, running it as a service, checking it registered.</Card>
<Card title="Scale" link="/workers/scale" icon="network">Concurrency, prefetch and processes; queue limits, throttles and pauses; measured rates.</Card>
<Card title="Manage" link="/workers/manage" icon="terminal">Deploys without lost work, version rules, the SDK token, watching the fleet.</Card>
<Card title="Troubleshoot" link="/troubleshooting/workers" icon="activity">A worker that does not register, jobs that are not picked up, expired leases, refused calls.</Card>
</CardGrid>

## What to know first

- **Delivery is at least once.** A worker that dies, or is cut off, has its tasks run again. Handlers must be safe to
  run twice: see [Best practices](/best-practices).
- **A worker stops cleanly on SIGTERM**: no new work, finish what is running, report, exit.
- **It shows on the console's Workers page** while it is alive.
- **A lapsed licence does not stop it.** The SDK gateway keeps serving; Pro features follow the Pro key
  ([Licence and Pro key](/operate/licence)).

<Screenshot name="workers" alt="The console's Workers page: one card per worker node with its team, service, process id, version, uptime, fibers in use, CPU, memory and queues." caption="The Workers page: every registered worker and what it serves (mock data)." />
