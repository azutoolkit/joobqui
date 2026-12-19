# Troubleshooting

Find what you see in the left column. Every entry on the pages behind it says what you see, why, and what to do.

An error that carries a code such as `JQ-101` has a page of its own: follow the address printed with it, or look the
code up in the [list of error codes](https://www.joobq.io/errors).

## The server

| You see | Go to |
|---|---|
| The server exits at start, restarts in a loop, or is unhealthy | [The server will not start](./server-start.md) |
| `ERROR:` or `WARNING:` lines at start | [The server will not start](./server-start.md#an-error-line-about-a-setting) |
| The setup page instead of the console; a lost setup code | [Setup and licence](./licence.md) |
| Connecting to JoobQ does not finish; reconnect; disconnect | [Setup and licence](./licence.md#connecting-the-server-does-not-finish) |
| `402 paid_license_required` | [Setup and licence](./licence.md#_402-paid-license-required-licence-expired) |
| `402 pro_required` (a server before 0.9.0 only) | [Setup and licence](./licence.md#_402-pro-required) |
| `402 pro_required` saying the key expired; a console banner about Pro (a server before 0.9.0 only) | [Setup and licence](./licence.md#_402-pro-required-with-a-message-that-the-key-expired) |
| Nobody can sign in; locked out; a lost second factor | [Sign-in and access](./access.md) |
| `403` on a call that should work; `429 rate_limited` | [Sign-in and access](./access.md#_403-forbidden-csrf-from-a-script) |
| Single sign-on fails; reset mail never arrives | [Sign-in and access](./access.md#single-sign-on-fails-or-the-provider-is-down) |
| Slow answers, `5xx` under load, backlogs | [Slow, or out of capacity](./capacity.md) |
| `503 unavailable`; Redis is full; too many database connections | [Slow, or out of capacity](./capacity.md#_503-unavailable) |
| Audit events do not reach the SIEM, arrive twice, or stopped | [Slow, or out of capacity](./capacity.md#audit-streaming-does-not-deliver) |
| Redis, PostgreSQL or the `/data` volume was lost | [Recovery](./recovery.md) |
| "cannot be opened with this key", "its key is missing" | [Recovery](./recovery.md#the-data-volume-or-its-key-is-lost) |

## Licensing

| You see | Go to |
|---|---|
| A code denied or expired; the portal cannot be reached | [Setup and licence](./licence.md#connecting-the-server-does-not-finish) |
| `409 deployment_limit_reached`; no Approve button | [Setup and licence](./licence.md#_409-deployment-limit-reached) |
| An old Last Heartbeat; a flagged server; a failed renewal | [Setup and licence](./licence.md#a-server-shows-an-old-last-heartbeat) |
| A connection mail for a server you do not know | [Setup and licence](./licence.md#a-connection-mail-arrived-for-a-server-you-do-not-know) |

## Workers

| You see | Go to |
|---|---|
| A worker does not show on the Workers page | [Worker troubleshooting](./workers.md#the-worker-does-not-show-on-the-workers-page) |
| `503 sdk_token_not_configured`, `401 sdk_token_required` | [Worker troubleshooting](./workers.md#_503-sdk-token-not-configured-401-sdk-token-required) |
| Jobs are not picked up | [Worker troubleshooting](./workers.md#jobs-are-not-picked-up) |
| `LeaseExpired`; a step or a run timed out | [Worker troubleshooting](./workers.md#a-job-or-step-failed-with-leaseexpired) |
| `422` on a blueprint | [Worker troubleshooting](./workers.md#_422-on-a-blueprint-the-worker-logs-a-refused-blueprint) |
| The dead letter queue keeps growing | [Worker troubleshooting](./workers.md#the-dead-letter-queue-keeps-growing) |
| `422 batch_member_unique` | [Worker troubleshooting](./workers.md#_422-batch-member-unique) |
| A Pro batch stays `pending`; a callback did not fire | [Worker troubleshooting](./workers.md#a-batch-stays-pending) |
| Schedules do not fire; throughput is low | [Worker troubleshooting](./workers.md#schedules-do-not-fire) |

## Before you ask for help

```sh
./joobqui doctor            # database, Redis, session secret, licence
./joobqui license:status    # the licence, as JSON
curl -sS https://jobs.example.com/api/v1/capabilities   # what this server has on, without sign-in
```

Every error answer of the API carries a `request_id`; the same id is in the server's log. Every code is in
[Error codes](/reference/errors).
