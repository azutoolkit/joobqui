---
description: >-
  Run a Crystal worker against your JoobQUI's Redis, watch a failing job reach
  the dead letters in the console, fix it and re-drive it.
icon: rocket
---

# Connect to JoobQUI and recover a failed job

*Tutorial · Core · JoobQUI*

You will run a worker whose job fails, find the failed job on JoobQUI's **Dead letters** page, fix the cause and re-drive it until it succeeds. You need the `order_worker` project from [Your first background job](https://joobq-website.onrender.com/docs/tutorials/first-background-job), a self-hosted JoobQUI you can sign in to as an operator ([Deploy self-hosted JoobQUI](../how-to/deploy-licensed-self-hosted.md)), and the URL of the Redis it uses.

{% stepper %}
{% step %}
## Write the worker

In `order_worker`, create `src/welcome_worker.cr`:

{% code title="src/welcome_worker.cr" %}
```crystal
require "joobq"

struct SendWelcomeEmailJob
  include JoobQ::Job

  @queue = "emails"
  getter recipient : String

  def initialize(@recipient : String)
  end

  def perform
    smtp = ENV["SMTP_HOST"]? || raise "SMTP_HOST is not set"
    puts "Sent welcome email to #{recipient} via #{smtp}"
  end
end

JoobQ.configure do |config|
  config.rest_api_enabled = false
  config.retries = 1 # one retry, so a failure reaches the dead letters in seconds
  queue "emails", 2, SendWelcomeEmailJob
end

JoobQ::WorkerRegistry.new.start # lists this process on the console's Workers page
SendWelcomeEmailJob.enqueue(recipient: "ada@example.com") if ARGV.includes?("--enqueue")
puts "Worker ready"
JoobQ.forge
```
{% endcode %}

The job fails while `SMTP_HOST` is unset; that is the fault you will repair.
{% endstep %}

{% step %}
## Run it against JoobQUI's Redis and enqueue a job

Replace the URL with your JoobQUI's Redis:

```sh
REDIS_URL=redis://127.0.0.1:6421/0 LOG_LEVEL=error crystal run src/welcome_worker.cr -- --enqueue
```

You should see the worker start, then two failures, a second or two apart (the first run and its one retry):

```
Worker ready
2026-11-06T01:55:02.303802Z  ERROR - Job processing failed: SMTP_HOST is not set -- job_id: "39cb966f-c68a-4a53-b403-e6f5c213294b", queue: "emails", job_type: "SendWelcomeEmailJob", error_type: "unknown_error", error_class: "Exception", retry_count: "0", worker_id: "emails-worker-1-95aa7084-17db-491f-b740-c7fd35a2c638", occurred_at: "2026-11-06T01:55:02Z"
2026-11-06T01:55:03.613600Z  ERROR - Job processing failed: SMTP_HOST is not set -- job_id: "39cb966f-c68a-4a53-b403-e6f5c213294b", queue: "emails", job_type: "SendWelcomeEmailJob", error_type: "unknown_error", error_class: "Exception", retry_count: "1", worker_id: "emails-worker-1-95aa7084-17db-491f-b740-c7fd35a2c638", occurred_at: "2026-11-06T01:55:03Z"
```

Press **Ctrl-C** to stop the worker.
{% endstep %}

{% step %}
## Find the job in the console

Sign in to JoobQUI and open **Dead letters**. You should see one entry on the `emails` queue with the error `SMTP_HOST is not set`.

[Screenshot: The Dead letters page with one emails job and the error SMTP_HOST is not set]
{% endstep %}

{% step %}
## Fix the cause and restart the worker

```sh
SMTP_HOST=localhost REDIS_URL=redis://127.0.0.1:6421/0 LOG_LEVEL=error crystal run src/welcome_worker.cr
```

You should see:

```
Worker ready
```

While it runs, the **Workers** page lists the process with the `emails` queue.
{% endstep %}

{% step %}
## Re-drive the job

On **Dead letters**, select the entry and click **Re-drive**. The worker's terminal should then show:

```
Sent welcome email to ada@example.com via localhost
```

The **Dead letters** page is empty again.
{% endstep %}
{% endstepper %}

You have recovered a failed job from the console: the job went back to its queue with its retries restored and ran with the fix in place.

## Next steps

- [Triage, redrive and export dead letters](../how-to/triage-and-redrive-dead-letters.md): handle many dead letters at once.
- [Retries, backoff and the DLQ](https://joobq-website.onrender.com/docs/explanation/retries-and-dead-letters): what happened between the two failures.
- [Build a durable workflow and saga](02-your-first-durable-workflow.md): the next tutorial.
