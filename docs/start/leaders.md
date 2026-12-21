---
title: For tech directors and managers
---

# For tech directors and managers

JoobQ runs background jobs and long-running workflows for teams that write services in different languages. This page
routes you to the facts behind a decision: what it is, how it is deployed, what it costs to run, and who can do what.
Each linked page states only what the code at this release does.

## In short

- **Three parts, all MIT licensed.** JoobQ Core is Redis-backed queues and jobs. JoobQ Pro (part of the same library
  from JoobQ 0.9.0) adds the durable workflow engine, workflow schedules, rate limiting, unique-job release modes,
  alerting and more. JoobQUI is the operator console and the SDK gateway, which you host yourself. None of them needs
  a licence key. See [Understanding JoobQ](../evaluate/README.md).
- **Your infrastructure.** The console, the API, the workers and the data run on your servers, on your PostgreSQL and
  Redis. The server makes no outbound call to JoobQ. See [Architecture and deployment](../evaluate/architecture.md).
- **Ten languages, one set of rules.** Crystal uses the libraries; nine SDKs talk to the gateway, which keeps retries,
  dead letters, leases and waits in one implementation, tested against a real server in every language.
- **Every feature is on.** Single sign-on, audit streaming to a SIEM and every JoobQ Pro feature are part of every
  server, and accounts are not limited. See [Core and Pro](../evaluate/README.md#core-and-pro).

## Read next

- [**Understanding JoobQ**](../evaluate/README.md): The three parts, how a job runs, how a workflow runs.
- [**Architecture at a glance**](../evaluate/architecture.md): Processes, stores, several instances, the deployment model.
- [**Core and Pro**](../evaluate/README.md#core-and-pro): Which features are JoobQ Core and which are JoobQ Pro. Both are free.
- [**Security and reliability brief**](../evaluate/security-and-reliability.md): Where your data goes, what depends on us, what is guaranteed and what is not.
- [**Security and governance**](../evaluate/security.md): Roles, credentials, the audit log, what is masked and sealed.
- [**Feature matrix**](../reference/feature-matrix.md): Every feature, its edition and its languages, built from the code.
