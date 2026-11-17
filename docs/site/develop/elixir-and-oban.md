# JoobQ's Elixir SDK and Oban

Both run background jobs inside your Elixir application, under its supervision tree. They differ in where a job lives and
what else can see it. This page helps you choose, and says what you give up either way. It is about design, not speed or
price: it makes no claim about either.

[Oban](https://github.com/oban-bg/oban) is a separate project, which this site does not document. What is said about it
here is its public positioning; check its documentation for the details of your version.
<!-- VERIFY: Oban's repository location and name (oban-bg/oban) and that it is the project meant by "Oban". -->

## The short version

**Choose Oban when** the jobs belong to an Elixir application that has a relational database, and you want a job to be
created or rolled back in the same database transaction as your own data, with nothing else to run.

**Choose JoobQ's Elixir SDK when** you already run, or want, a JoobQUI server: one place that shows the queues, workers,
dead letters and workflows of services in several languages, with roles, an audit trail and alerts, and your Elixir
workers are one more of them.

Neither is "the" answer for every system. They can run side by side in one application, on different queues, because they
share nothing: a job stored by one is invisible to the other.

## Where the jobs live

| | JoobQ's Elixir SDK | Oban |
|---|---|---|
| Where jobs are stored | In Redis, behind your JoobQUI server's SDK gateway. Your application talks HTTPS to the gateway and never holds Redis credentials. | In your application's database, through Ecto (PostgreSQL is its main store). |
| What the application needs besides itself | A self-hosted JoobQUI server (with a deployment licence) and its Redis. | A database it already has. |
| Enqueue in your database transaction | No. An enqueue is an HTTP call to the gateway and cannot join an Ecto transaction. | Yes: a job is a row, so it commits or rolls back with your data. |
| Languages that can enqueue and run the same queues | Any of the nine SDK languages, and Crystal: an Elixir job can be enqueued by name (`:job_type`) from a producer in another language. | Mainly Elixir. Its jobs are rows in a table, so other code can insert them, and its documentation describes implementations for other languages: check what it supports today. |
| Console | The JoobQUI console: queues, workers, dead letters, workflows, schedules, roles, audit log, alerts. | Its own dashboard product and your own tooling. |
| Workflows, batches, rate limits | JoobQ Pro: the joobq-pro engine conducts workflow runs; batches and rate limits are gateway calls. They need a Pro key. | Part of Oban's commercial tier, Oban Pro, as far as its public documentation says. |
| Delivery | At least once: a lease that is not renewed expires and the job runs again, so handlers must be idempotent. | At least once as well, in the usual sense of a retried job; see its documentation for how a crashed run is recovered. |
| Telemetry | `:telemetry` spans for enqueue, schedule, rate limit, batch, job, workflow, blueprint and request. | `:telemetry` events. |
| Age of the Elixir package | Young: 0.1.1, not yet on Hex (install from the repository until the first release). | Established, with a long release history and a large Elixir-specific ecosystem. |

<!-- VERIFY: Oban stores jobs through Ecto in a relational database, PostgreSQL being the main one (SQLite and MySQL support: not stated here on purpose). -->
<!-- VERIFY: Oban needs no service besides the database (no Redis). -->
<!-- VERIFY: an Oban job can be inserted in the same Ecto transaction as application data (Oban.insert with Ecto.Multi). -->
<!-- VERIFY: "Its own dashboard product": Oban Web exists as a separate dashboard; whether it is paid, open source or bundled may have changed. -->
<!-- VERIFY: workflows, batches and rate limiting are Oban Pro (commercial) features; some Pro features may have moved into the open-source package. -->
<!-- VERIFY: Oban delivers at least once and recovers a run whose node crashed (its rescue behaviour depends on version and plugins). -->
<!-- VERIFY: Oban emits :telemetry events. -->
<!-- VERIFY: Oban's languages: it is an Elixir library; an implementation for Python sharing its jobs table is reported, and any language can insert job rows. Name what its documentation supports today. -->
<!-- VERIFY: "established, with a long release history and a large Elixir-specific ecosystem" is a statement about Oban's maturity and community, not measured here. -->

## Why the difference matters

**Transactions.** With Oban, "save the order and enqueue its receipt" is one atomic step. With the SDK it is two: save, then
enqueue after the commit. If the enqueue fails after the commit, the job is lost unless you send it again; a call that
ends in `:transport` or `:bad_response` may have stored the job, so give it a `unique_key` and retry safely (see
[Unique jobs](./unique-jobs.md)). If you need the atomic form and nothing else about JoobQ, that is a reason to choose Oban.

**One console for several languages.** If the same queues are fed or served by Python, TypeScript, Go or Crystal as well,
the SDK puts the Elixir workers on the same Workers page, with the same roles and audit trail (see
[Middleware and request context](./middleware.md) for the request context that crosses languages). A database-backed
library serves the code that can reach its database; it is not a gateway for other services over HTTPS.
<!-- VERIFY: whether Oban offers a way for services in other languages to enqueue or run jobs without database access. -->

**What you operate.** The SDK needs a JoobQUI server and a Redis: both are yours to run (see
[Deploy](../operate/deploy/index.md)). Oban needs neither. If you do not otherwise run them, that is more to operate, which
this page does not try to size.

**Workflows.** JoobQ workflows are blueprints that the joobq-pro engine conducts; the Elixir worker runs the steps
(`JoobQ.Workflow`, see [Elixir](./elixir.md#workflows-joobq-pro)). They need a Pro key. If you need workflows, compare the
commercial tier of each, on features and licence terms, rather than the open-source parts.

## Moving between them

There is no importer. A job stored by one is not visible to the other, and their job types, retry rules and schedules are
separate. To move a queue, run both for a while: stop enqueueing to the old one, let it drain, then remove it. Make every
handler idempotent first, because during the overlap a job can be enqueued twice.

## See also

- [Elixir](./elixir.md): install, supervision-tree setup and every call of the SDK.
- [SDKs: install and connect](./index.md): the other languages and the gateway.
- [Jobs](./jobs.md), [Schedules](./schedules.md), [Durable workflows](./workflows/index.md).
