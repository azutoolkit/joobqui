---
description: >-
  Add schedules to JoobQUI's configuration, run and pause them from the
  console, and create an alert rule that fires on dead letters.
icon: clock
---

# Automate schedules and alerts

*Tutorial · JoobQUI*

You will give JoobQUI two recurring schedules, run one on demand and pause the other, then create an alert rule that fires when a job dead-letters and acknowledge it. You need a self-hosted JoobQUI that you can restart, running its web process and a `joobqui-selfhosted --worker` process, and an operator account.

{% hint style="info" %}
**Alert rules need JoobQ Pro.** The schedules are Core. Alert rules are evaluated by JoobQ Pro's alert manager: without a Pro key on the server (`GET /api/v1/capabilities` reports `features.pro: false`) the server builds no alert manager and the **Alerts** page has nothing to show. A deployment licensed through the portal gets its Pro key with its licence heartbeat; restart the server once after the first one arrives.
{% endhint %}

{% stepper %}
{% step %}
## Add schedules to the configuration

Create a JoobQ configuration file for JoobQUI, for example `joobq.yml`:

{% code title="joobq.yml" %}
```yaml
joobq:
  queues:
    test:
      job_class: "TestJob"
      workers: 1
    fail:
      job_class: "FailJob"
      workers: 1
  schedulers:
    - timezone: "UTC"
      recurring_jobs:
        - interval: "10 seconds"
          job: "TestJob"
          args: {x: 1}
        - interval: "30 seconds"
          job: "FailJob"
```
{% endcode %}

`TestJob` and `FailJob` are job classes built into JoobQUI; `FailJob` always fails. A schedule can name only a job class compiled into JoobQUI (`EmailJob`, `FailJob`, `TestJob`, `SealedEmailJob`).
{% endstep %}

{% step %}
## Restart JoobQUI with the file

Set `JOOBQ_CONFIG_FILE` to the file's path for both the web process and the `--worker` process, and restart them. Open **Schedules**. You should see two schedules, `TestJob` (every 10 seconds) and `FailJob` (every 30 seconds), each with its next run times in UTC.
{% endstep %}

{% step %}
## Run one now and pause the other

On `TestJob`, click **Run now**: JoobQUI enqueues a `TestJob` on the `test` queue at once and shows its job id. On `FailJob`, click **Pause**: its status changes to paused, and the schedule runner skips its ticks until you resume it.
{% endstep %}

{% step %}
## Create an alert rule

Open **Alerts** and click **Create rule**:

- **Name**: `Dead letters`
- **Metric**: Jobs dead
- **Operator**: `>=`
- **Threshold**: `1`
- **Severity**: warning

Save it. Rules apply to the whole system; a rule cannot name one queue.
{% endstep %}

{% step %}
## Watch it fire and acknowledge it

Click **Resume** on `FailJob`. Within a few seconds of the job's last retry, the alert appears under the active alerts with a message like:

```
Dead letters: dead is 3.0 (threshold: dead >= 1.0)
```

Click **Acknowledge**. The alert's status changes to acknowledged.
{% endstep %}
{% endstepper %}

You have scheduled jobs from JoobQUI's configuration, operated them from the console, and been alerted by a rule when jobs died.

## Next steps

- [Cron and recurring jobs](https://joobq-website.onrender.com/docs/explanation/delayed-and-recurring-jobs): which schedules go through a queue.
- [Operate workflows in production](../how-to/operate-workflows-in-production.md): workflow schedules, for your own workflows.
- [Configuration and environment variables](../reference/configuration-and-env-vars.md): `JOOBQ_CONFIG_FILE` and the rest.
