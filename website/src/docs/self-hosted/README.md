---
description: Run JoobQUI on your own servers: install it, give it its licence and Pro key, configure, monitor, back up and upgrade it.
---

# Self-hosted JoobQUI

A self-hosted JoobQUI is one binary, `joobqui-selfhosted` (`./joobqui` inside the image), with PostgreSQL and your Redis
beside it. It serves the console under `/ui/`, the API under `/api/v1`, the SDK gateway under `/api/v1/sdk` for workers in
Python, TypeScript, Ruby, Go, Rust, Java, PHP and .NET, and Prometheus metrics at `/metrics`. Crystal workers do not need
it: they run on the JoobQ shards against the same Redis.

The server needs a deployment licence (a `jq_lic_...` key) from the [control plane](/docs/control-plane) to start, and a
JoobQ Pro key for workflows, alerts, rate limiting and the other Pro features. A deployment registered in the portal gets
both from the portal.

The full walkthrough, from purchase to a running worker, is [Deploy self-hosted JoobQUI](/docs/how-to/deploy-licensed-self-hosted);
the portal side is [Get a licence and connect your deployment](/docs/how-to/get-a-licence-and-connect). The pages below
are the steps one at a time, and what to do once it runs.

## Install

* [Install with Docker Compose](install.md) · JoobQUI
* [Install the licence and the Pro key](licence.md) · Pro · JoobQUI
* [What runs without a Pro key](core-and-pro.md) · Core · Pro · JoobQUI

## Configure

* [Configure the server](configure.md) · JoobQUI

## Operate

* [Run workers and more instances](workers-and-instances.md) · JoobQUI
* [Monitor the server](monitoring.md) · JoobQUI
* [Back up and keep data](backups-and-retention.md) · JoobQUI
* [Upgrade](upgrading.md) · Pro · JoobQUI
