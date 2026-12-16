---
title: For tech directors and managers
---

<p class="jq-eyebrow">Start here · Tech directors and managers</p>

# For tech directors and managers

JoobQ runs background jobs and long-running workflows for teams that write services in different languages. This page
routes you to the facts behind a decision: what it is, how it is deployed, what it costs to run, and who can do what.
Each linked page states only what the code at this release does.

## In short

- **Three parts, all free.** JoobQ is Redis-backed queues and jobs. JoobQ Pro adds the durable workflow engine,
  workflow schedules, rate limiting, unique-job release modes, alerting and more. JoobQUI is the operator console and
  the SDK gateway. All three are open source under the MIT License: no licence key, no tiers, no seat or server limits.
  See [Understanding JoobQ](/evaluate/).
- **Your infrastructure.** The console, the API, the workers and the data run on your servers, on your PostgreSQL and
  Redis. The server contacts no service of ours: what you pay for is the machines you run it on. See
  [Architecture and deployment](/evaluate/architecture).
- **Ten languages, one set of rules.** Crystal uses the libraries; nine SDKs talk to the gateway, which keeps retries,
  dead letters, leases and waits in one implementation, tested against a real server in every language.

## Read next

<CardGrid>
<Card title="Understanding JoobQ" link="/evaluate/" icon="book">The three parts, how a job runs, how a workflow runs.</Card>
<Card title="Architecture at a glance" link="/evaluate/architecture" icon="network">Processes, stores, several instances, the deployment model.</Card>
<Card title="Security and governance" link="/evaluate/security" icon="shield">Roles, credentials, the audit log, what is masked and sealed.</Card>
<Card title="Feature matrix" link="/reference/feature-matrix" icon="layers">Every feature, its library and its languages, built from the code.</Card>
</CardGrid>
