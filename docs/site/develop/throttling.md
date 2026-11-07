# Queue throttling and controls

These are **Core** and are applied by the server when a worker claims a task, whatever language the worker is written in.
They are not the same as [rate limiting](./rate-limiting.md), which your own code calls (see
[Comparisons](./comparisons.md)).

## Pause, resume, clear, concurrency

From the console's **Queues** page or the API (operator):

| Route | Effect |
|---|---|
| `POST /api/v1/queues/:name/pause`, `.../resume` | Workers stop taking the queue's jobs; the pause is shared by every process |
| `PUT /api/v1/queues/:name/concurrency` | Asks for a different concurrency on the queue. The SDK gateway enforces it at claim time: the queue's jobs and the workflow steps sent to it as a task queue share the limit |
| `POST /api/v1/queues/:name/clear` | Deletes every waiting job of the queue |

The SDK gateway has no route for these: management happens in the console, and the gateway applies it when it hands out
tasks.

<Screenshot name="queues" alt="The console's Queues page: one card per queue with its waiting, running and dead counts, utilisation, a concurrency slider, and Pause and Clear buttons." caption="The Queues page: pause, resume, clear and concurrency per queue (mock data)." />

## Throttling

A JoobQ queue can carry a throttle, `{limit, period}`: at most `limit` jobs per `period`. In Crystal it is the fourth
argument of the queue macro:

```crystal
JoobQ.configure do
  queue "my_queue", 10, MyJob, {limit: 100, period: 1.minute}
end
```

For SDK workers, the gateway applies the throttle of a queue its process knows from JoobQ's configuration: at most one claim
per `period / limit`, cluster-wide (a Redis key per queue), and one task per poll from a throttled queue. An empty queue
spends no throttle slot.

::: warning A throttle for an SDK-only queue
The gateway reads the throttle from the queues defined in its own JoobQ configuration (`JoobQ.config.queues`). A queue that
only SDK workers use is not defined there in the shipped self-hosted server, so it has no throttle. For a rate your code
controls, use [rate limiting](./rate-limiting.md) (Pro).
:::
