---
title: For infra and platform teams
---

<p class="jq-eyebrow">Start here · Infra and platform teams</p>

# For infra and platform teams

A self-hosted JoobQUI is one binary (`joobqui-selfhosted`) with PostgreSQL and Redis beside it. Its state lives in those
two stores, so you scale it by running more instances behind a load balancer, with no sticky sessions. Workers in any
language reach it over HTTPS with one SDK token and never hold the Redis credentials.

## Stand it up

<CardGrid>
<Card title="Quickstart" link="/quickstart" icon="rocket">The Compose file, the setup page, the first admin, a first job.</Card>
<Card title="Self-hosted server" link="/operate/" icon="server">What it needs, how to start, check and stop it, health checks.</Card>
<Card title="Configuration" link="/reference/configuration" icon="terminal">Every environment variable, from the example env file.</Card>
<Card title="Deploy" link="/operate/deploy/" icon="layers">Docker Compose, a single container, an unattended install, TLS and proxies.</Card>
</CardGrid>

## Run it

<CardGrid>
<Card title="Scale the server" link="/operate/scale/" icon="network">More instances behind a load balancer, what runs once, capacity.</Card>
<Card title="Workers" link="/workers/" icon="layers">Deploy, scale, manage and troubleshoot the processes that run your jobs.</Card>
<Card title="Monitoring" link="/operate/monitoring" icon="activity">Prometheus metrics at /metrics and what to watch.</Card>
<Card title="Backups and retention" link="/operate/retention" icon="database">What to back up, retention, the workflow archive, erasure.</Card>
<Card title="Upgrading" link="/operate/upgrading" icon="refresh">Versions that must match and the order to upgrade in.</Card>
<Card title="Accounts, SSO, 2FA, roles" link="/operate/access" icon="shield">Sign-up policy, API tokens, two-factor, OpenID Connect.</Card>
<Card title="Auditing" link="/operate/auditing" icon="book">What is recorded, and how to export it.</Card>
</CardGrid>

## What runs where

The processes, what lives in Redis and in PostgreSQL, and how instances share work are in
[Architecture and deployment](/evaluate/architecture). The [Command line](/reference/cli) lists the tasks
(`migrate`, `doctor`, `accounts:create`, `invites:create`, ...), and [Troubleshooting](/troubleshooting/) the answers you
are most likely to meet (`503 sdk_token_not_configured`, `401 sdk_token_required`, `LeaseExpired`, jobs that are not picked up).
