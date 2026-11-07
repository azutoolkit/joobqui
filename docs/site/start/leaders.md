---
title: For tech directors and managers
---

<p class="jq-eyebrow">Start here · Tech directors and managers</p>

# For tech directors and managers

JoobQ runs background jobs and long-running workflows for teams that write services in different languages. This page
routes you to the facts behind a decision: what it is, how it is deployed, what needs a paid key, and who can do what.
Each linked page states only what the code at this release does.

## In short

- **Three parts.** JoobQ Core (MIT) is Redis-backed queues and jobs. JoobQ Pro (licence key) adds the durable workflow
  engine, workflow schedules, rate limiting, unique-job release modes, alerting and more. JoobQUI is the operator
  console and the SDK gateway, self-hosted with a deployment licence. See [Understanding JoobQ](/evaluate/).
- **Your infrastructure.** The console, the API, the workers and the data run on your servers, on your PostgreSQL and
  Redis. The portal at app.joobq.io issues and renews licences and Pro keys; each server checks in every 15 minutes, and
  the keys are verified offline. See [Architecture and deployment](/evaluate/architecture).
- **Nine languages, one set of rules.** Crystal uses the libraries; eight SDKs talk to the gateway, which keeps retries,
  dead letters, leases and waits in one implementation checked by one conformance suite.
- **When a licence lapses, work keeps running.** The console's operations routes answer `402`, but the SDK gateway keeps
  serving, so workers and producers continue. See [Licensing: Core and Pro](/evaluate/licensing).

## Read next

<CardGrid>
<Card title="Understanding JoobQ" link="/evaluate/" icon="book">The three parts, how a job runs, how a workflow runs.</Card>
<Card title="Architecture at a glance" link="/evaluate/architecture" icon="network">Processes, stores, several instances, deployment models.</Card>
<Card title="Core and Pro" link="/evaluate/licensing" icon="scale">What needs a key, what happens without one, when the key changes.</Card>
<Card title="Security and governance" link="/evaluate/security" icon="shield">Roles, credentials, the audit log, what is masked and sealed.</Card>
<Card title="The control plane" link="/control-plane/" icon="building">The portal: licences, deployments, Pro keys, organization admins.</Card>
<Card title="Feature matrix" link="/reference/feature-matrix" icon="layers">Every feature, its edition and its languages, built from the code.</Card>
</CardGrid>
