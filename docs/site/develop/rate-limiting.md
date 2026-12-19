# Rate limiting

<ProNote feature="Rate limiting" />

`rate_limit(key, limit, period_ms)` (`rateLimit`, `RateLimit`, `RateLimitAsync`) reserves one slot of a sliding-window
limit with `POST /api/v1/sdk/rate-limit`. The key is yours (a tenant, a partner API, a job class). The check and the
reservation are one atomic step.

- The answer is always `200 {allowed, retry_after_ms}` for a valid call, **never 429**: `allowed: true` means a slot was
  granted and consumed; `allowed: false` gives the milliseconds until one frees up.
- It does not enqueue, delay or block anything: your code decides what to do with the answer (wait, re-enqueue with
  `delay_ms`, skip).

<!--@include: ../snippets/rate-limit.md-->

The worker above reserves three slots of a limit of 2 per 60 seconds: the first two are allowed, the third is denied with
a positive `retry_after_ms`.

## Options

| Field | Range |
|---|---|
| `key` | 1 to 200 characters |
| `limit` | 1 to 10,000,000 |
| `period_ms` | 1 to 86,400,000 (a day) |

A value out of range answers `422 invalid_request`.

## Crystal

Crystal code calls `JoobQPro::RateLimiter.reserve` directly; JoobQ Pro also has a rate-limit middleware for Crystal
jobs.
