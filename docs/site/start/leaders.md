---
title: For tech directors and managers
---

<p class="jq-eyebrow">Start here · Tech directors and managers</p>

# For tech directors and managers

JoobQ runs background jobs and long-running workflows for teams that write services in different languages. This page
routes you to the facts behind a decision: what it is, how it is deployed, what it costs to run, and who can do what.
Each linked page states only what the code at this release does.

## In short

- **Three parts, all MIT licensed.** JoobQ Core is Redis-backed queues and jobs. JoobQ Pro (part of the same library
  from JoobQ 0.9.0) adds the durable workflow engine, workflow schedules, rate limiting, unique-job release modes,
  alerting and more. JoobQUI is the operator console and the SDK gateway, which you host yourself. None of them needs
  a licence key. See [Understanding JoobQ](/evaluate/).
- **Your infrastructure.** The console, the API, the workers and the data run on your servers, on your PostgreSQL and
  Redis. The server makes no outbound call to JoobQ. See [Architecture and deployment](/evaluate/architecture).
- **Ten languages, one set of rules.** Crystal uses the libraries; nine SDKs talk to the gateway, which keeps retries,
  dead letters, leases and waits in one implementation, tested against a real server in every language.
- **Every feature is on.** Single sign-on, audit streaming to a SIEM and every JoobQ Pro feature are part of every
  server, and accounts are not limited. See [Core and Pro](/evaluate/#core-and-pro).

## Read next

<CardGrid>
<Card title="Understanding JoobQ" link="/evaluate/" icon="book">The three parts, how a job runs, how a workflow runs.</Card>
<Card title="Architecture at a glance" link="/evaluate/architecture" icon="network">Processes, stores, several instances, the deployment model.</Card>
<Card title="Core and Pro" link="/evaluate/#core-and-pro" icon="scale">Which features are JoobQ Core and which are JoobQ Pro. Both are free.</Card>
<Card title="Security and reliability brief" link="/evaluate/security-and-reliability" icon="shield">Where your data goes, what depends on us, what is guaranteed and what is not.</Card>
<Card title="Security and governance" link="/evaluate/security" icon="shield">Roles, credentials, the audit log, what is masked and sealed.</Card>
<Card title="Feature matrix" link="/reference/feature-matrix" icon="layers">Every feature, its edition and its languages, built from the code.</Card>
</CardGrid>
