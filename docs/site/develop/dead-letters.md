# Dead letters

A job lands in the dead letter queue when its retries are used up, when it raises a non-retryable error, or when its lease
expired with no retry left (`LeaseExpired`). An SDK failure keeps what the worker reported: `error_class`,
`error_message`, the stack frames and the raw trace, shown on the console's dead-letter page.

## From the console or the API

| Route | Role | What it does |
|---|---|---|
| `GET /api/v1/dlq?queue&cursor&limit` | viewer | Page through the dead letters, newest first |
| `POST /api/v1/dlq/redrive {jids}` | operator | Put them back on their queues |
| `POST /api/v1/dlq/purge {jids}` or `{queue, all: true}` | operator | Delete them |
| `GET /api/v1/export/dlq?format=csv\|json&queue&limit` | viewer | Download them (at most 10,000 entries and 10 MB of JSON; CSV has no payloads) |

Bulk calls answer `{succeeded, missing, unredrivable, conflicted}`, and are audited as `dlq.redrive` and `dlq.purge`.
Payload values with secret-looking keys are masked in every answer, and sealed fields show as encrypted.

<Screenshot name="dead-letters" alt="The console's Dead letters page: a list of failed jobs with their queue, error class, error message and when they failed." caption="The dead-letter page: each job's error class and message; a row opens the stack trace (mock data)." />

## Retention

Dead letters are kept for ever unless `JOOBQUI_DLQ_RETENTION_DAYS` is set (1 to 36500); see
[Backups and retention](/operate/retention).

## In code

Every SDK's non-retryable error sends a job to the dead letter queue at once:

<!--@include: ../snippets/job-retry.md-->
