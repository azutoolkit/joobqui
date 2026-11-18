---
title: For developers
---

<p class="jq-eyebrow">Start here · Developers</p>

# For developers

You write the handlers; the server keeps the rules. Jobs and workflows are code in your own language: Crystal on the JoobQ
libraries, or Python, TypeScript, Ruby, Go, Rust, Java, PHP, .NET or Elixir through a thin SDK that talks to the server's SDK
gateway over HTTPS. Every example on this site is tested against a real server in all ten languages, so what you copy
is what is tested.

## Your first hour

<CardGrid>
<Card title="Run a server" link="/quickstart" icon="rocket">From the licence to a running server, a worker and a first job.</Card>
<Card title="Install an SDK and connect" link="/develop/" icon="terminal">Reference the SDK, give it the origin and the SDK token, start a worker.</Card>
<Card title="Define and enqueue jobs" link="/develop/jobs" icon="layers">Retries with backoff, delays, run-at, options, the dead letter queue.</Card>
<Card title="Write a workflow" link="/develop/workflows/" icon="workflow" tag="Pro">Steps the engine conducts, with references between them.</Card>
</CardGrid>

## Pick your language

Python, TypeScript, Ruby, Go and Rust install from their package registries (`pip install joobq`, `npm install joobq`,
`gem install joobq`, `go get github.com/azutoolkit/joobq-sdk-go`, `cargo add joobq`); Java, PHP, .NET and Elixir are not on a
registry yet, so copy `sdks/<language>/` and reference it by path. This is how the repository's example worker in each
language references the SDK (by path, since it runs against the checkout):

<!--@include: ../snippets/sdk-install.md-->

## Then

<CardGrid>
<Card title="Schedules" link="/develop/schedules" icon="refresh">Cron or every, from code or YAML; workflow schedules with Pro.</Card>
<Card title="Unique jobs" link="/develop/unique-jobs" icon="key">A unique key held while locked (Core) or until executed (Pro).</Card>
<Card title="Middleware and request context" link="/develop/middleware" icon="network">Your application's own dependencies and the request context in every handler.</Card>
<Card title="Request context" link="/develop/request-context" icon="layers">Attach a tenant and request id to a job, and read them in any language.</Card>
<Card title="Payload encryption" link="/develop/encryption" icon="shield">Fields sealed before the job is stored.</Card>
<Card title="Sagas and compensation" link="/develop/workflows/sagas" icon="workflow" tag="Pro">Undo the completed steps when a later one fails for good.</Card>
<Card title="Signals and timers" link="/develop/workflows/signals-timers" icon="activity" tag="Pro">Durable waits that survive any worker crash.</Card>
</CardGrid>

When something does not behave, start with [Troubleshooting](/troubleshooting/) and the
[Best practices](/best-practices). Every route and field is in the [REST API reference](/reference/rest-api).
