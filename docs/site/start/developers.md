---
title: For developers
---

<p class="jq-eyebrow">Start here · Developers</p>

# For developers

You write the handlers; the server keeps the rules. Jobs and workflows are code in your own language: Crystal on the JoobQ
libraries, or Python, TypeScript, Ruby, Go, Rust, Java, PHP or .NET through a thin SDK that talks to the server's SDK
gateway over HTTPS. Every code sample on this site is a region of a conformance worker that `script/sdk-conformance` runs
against a real server, so what you copy is what is tested.

## Your first hour

<CardGrid>
<Card title="Run a server" link="/quickstart" icon="rocket">Docker Compose, the first admin, an example worker.</Card>
<Card title="Install an SDK and connect" link="/develop/" icon="terminal">Reference the SDK, give it the origin and the SDK token, start a worker.</Card>
<Card title="Define and enqueue jobs" link="/develop/jobs" icon="layers">Retries with backoff, delays, run-at, options, the dead letter queue.</Card>
<Card title="Write a workflow" link="/develop/workflows/" icon="workflow" tag="Pro">Steps the engine conducts, with references between them.</Card>
</CardGrid>

## Pick your language

Each SDK is a copy of `sdks/<language>/` referenced by path (none is on a package registry yet). This is how the
conformance worker of each language references it:

<!--@include: ../snippets/sdk-install.md-->

## Then

<CardGrid>
<Card title="Schedules" link="/develop/schedules" icon="refresh">Cron or every, from code or YAML; workflow schedules with Pro.</Card>
<Card title="Unique jobs" link="/develop/unique-jobs" icon="key">A unique key held while locked (Core) or until executed (Pro).</Card>
<Card title="Middleware and app context" link="/develop/middleware" icon="network">Your application container and the request context in every handler.</Card>
<Card title="Payload encryption" link="/develop/encryption" icon="shield">Fields sealed before the job is stored.</Card>
<Card title="Sagas and compensation" link="/develop/workflows/sagas" icon="workflow" tag="Pro">Undo the completed steps when a later one fails for good.</Card>
<Card title="Signals and timers" link="/develop/workflows/signals-timers" icon="activity" tag="Pro">Durable waits that survive any worker crash.</Card>
</CardGrid>

When something does not behave, start with [Troubleshooting](/troubleshooting/) and the
[Best practices](/best-practices). Every route and field is in the [REST API reference](/reference/rest-api).
