---
title: For infra and platform teams
---

# For infra and platform teams

A self-hosted JoobQUI is one binary (`joobqui-selfhosted`) with PostgreSQL and Redis beside it. Its state lives in those
two stores, so you scale it by running more instances behind a load balancer, with no sticky sessions. Workers in any
language reach it over HTTPS with one SDK token and never hold the Redis credentials.

## Stand it up

- [**Quickstart**](../quickstart.md): The Compose file, the setup page, the first admin, a first job.
- [**Self-hosted server**](../operate/README.md): What it needs, how to start, check and stop it, health checks.
- [**Configuration**](../reference/configuration.md): Every environment variable, from the example env file.
- [**Deploy**](../operate/deploy/README.md): Docker Compose, a single container, an unattended install, TLS and proxies.

## Run it

- [**Scale the server**](../operate/scale/README.md): More instances behind a load balancer, what runs once, capacity.
- [**Workers**](../workers/README.md): Deploy, scale, manage and troubleshoot the processes that run your jobs.
- [**Monitoring**](../operate/monitoring.md): Prometheus metrics at /metrics and what to watch.
- [**Backups and retention**](../operate/retention.md): What to back up, retention, the workflow archive, erasure.
- [**Upgrading**](../operate/upgrading.md): Versions that must match and the order to upgrade in.
- [**Accounts, SSO, 2FA, roles**](../operate/access.md): Sign-up policy, API tokens, two-factor, OpenID Connect.
- [**Auditing**](../operate/auditing.md): What is recorded, and how to export it.

## What runs where

The processes, what lives in Redis and in PostgreSQL, and how instances share work are in
[Architecture and deployment](../evaluate/architecture.md). The [Command line](../reference/cli.md) lists the tasks
(`migrate`, `doctor`, `accounts:create`, `invites:create`, ...), and [Troubleshooting](../troubleshooting/README.md) the answers you
are most likely to meet (`503 sdk_token_not_configured`, `401 sdk_token_required`, `LeaseExpired`, jobs that are not picked up).
