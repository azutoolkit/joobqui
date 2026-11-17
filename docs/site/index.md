---
layout: home
hero:
  name: JoobQ
  text: Background jobs and durable workflows, in ten languages
  tagline: JoobQ Core queues and jobs, JoobQ Pro workflows, and the JoobQUI console that runs them on your own Redis and PostgreSQL.
  image:
    src: /joobq-logo.svg
    alt: JoobQ
  actions:
    - theme: brand
      text: Quickstart
      link: /quickstart
    - theme: alt
      text: Write a worker
      link: /develop/
    - theme: alt
      text: Core and Pro
      link: /evaluate/licensing
features:
  - icon: <svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.75" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="m12.83 2.18a2 2 0 0 0-1.66 0L2.6 6.08a1 1 0 0 0 0 1.83l8.58 3.91a2 2 0 0 0 1.66 0l8.58-3.9a1 1 0 0 0 0-1.83Z"/><path d="m22 17.65-9.17 4.16a2 2 0 0 1-1.66 0L2 17.65"/><path d="m22 12.65-9.17 4.16a2 2 0 0 1-1.66 0L2 12.65"/></svg>
    title: Jobs (Core)
    details: Enqueue now, later or at a time; retries with backoff, a dead letter queue, sealed fields, unique keys, schedules and worker middleware.
    link: /develop/jobs
  - icon: <svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.75" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><rect width="8" height="8" x="3" y="3" rx="2"/><path d="M7 11v4a2 2 0 0 0 2 2h4"/><rect width="8" height="8" x="13" y="13" rx="2"/></svg>
    title: Workflows (Pro)
    details: Steps the joobq-pro engine conducts, with retries, timeouts, heartbeats, sagas, signals, timers, queries and client reads.
    link: /develop/workflows/
  - icon: <svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.75" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="m5 8 6 6"/><path d="m4 14 6-6 2-3"/><path d="M2 5h12"/><path d="M7 2h1"/><path d="m22 22-5-10-5 10"/><path d="M14 18h6"/></svg>
    title: Ten languages
    details: Crystal runs on the JoobQ libraries; Python, TypeScript, Ruby, Go, Rust, Java, PHP, .NET and Elixir use thin SDKs over the gateway. The examples on this site are the workers of the SDK test suite, run against a real server in every language.
    link: /reference/feature-matrix
  - icon: <svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.75" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><rect width="20" height="14" x="2" y="3" rx="2"/><line x1="8" x2="16" y1="21" y2="21"/><line x1="12" x2="12" y1="17" y2="21"/></svg>
    title: The console
    details: Queues, jobs, dead letters, workers, schedules, workflows, roles, single sign-on, two-factor authentication and an audit log.
    link: /operate/
---

<div class="vp-doc jq-home">

<p class="jq-eyebrow">Start here</p>

## Pick your track

<AudienceTracks />

<p class="jq-eyebrow">One job, ten languages</p>

## The same job in every language

A job is a named handler on a queue, defined once with its retries; a returned value completes it, an exception fails it.
Pick a language: the choice holds on every page of this site.

<!--@include: ./snippets/job-define.md-->

Then a worker connects to the server's SDK gateway with the origin and the SDK token and long-polls for tasks:
[SDKs: install and connect](/develop/). Elixir has a page of its own, [Elixir](/develop/elixir), and one for choosing
between it and Oban, [JoobQ's Elixir SDK and Oban](/develop/elixir-and-oban).

<p class="jq-eyebrow">The console</p>

## Operate it from one place

<Screenshot name="overview" alt="The JoobQUI console's Overview page: active workflows, jobs per second, failed jobs, worker nodes and p99 latency, with throughput and latency charts and the queues below." caption="The console's Overview page (mock data). Queues, jobs, dead letters, workers, schedules, workflows, access and audit each have a page of their own." />

</div>
