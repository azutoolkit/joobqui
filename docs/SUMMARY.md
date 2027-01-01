# Table of contents

* [Introduction](README.md)

## Getting started

* [Quickstart](quickstart.md)
* [For developers](start/developers.md)
* [For infra and platform teams](start/platform.md)
* [For tech directors and managers](start/leaders.md)

## Concepts

* [Understanding JoobQ](evaluate/README.md)
* [Architecture and deployment](evaluate/architecture.md)
* [Security model](evaluate/security.md)
* [Security and reliability brief](evaluate/security-and-reliability.md)

## Self-hosted server

* [Overview](operate/README.md)
* [Deploy](operate/deploy/README.md)
  * [Docker Compose](operate/deploy/compose.md)
  * [A single container](operate/deploy/container.md)
  * [Unattended install](operate/deploy/unattended.md)
  * [TLS and proxies](operate/deploy/proxy.md)
  * [First sign-in](operate/deploy/first-steps.md)
* [Scale: more instances](operate/scale/README.md)
  * [Capacity](operate/scale/capacity.md)
  * [Benchmarks](operate/scale/benchmarks.md)
* [Start, check, stop](operate/lifecycle.md)
* [Settings in the console](operate/configuration.md)
* [Accounts, SSO, 2FA, roles](operate/access.md)
* [Monitoring](operate/monitoring.md)
* [Look at production](operate/look-at-production.md)
* [Backups and retention](operate/retention.md)
* [Secrets](operate/secrets.md)
* [Auditing](operate/auditing.md)
* [Audit streaming (SIEM)](operate/audit-streaming.md)
* [Upgrading](operate/upgrading.md)
* [Changelog](operate/changelog.md)

## Workers

* [Overview](workers/README.md)
* [Deploy](workers/deploy.md)
* [Scale](workers/scale.md)
* [Manage](workers/manage.md)

## Develop

* [SDKs: install and connect](develop/README.md)
* [Jobs](develop/jobs.md)
* [Unique jobs](develop/unique-jobs.md)
* [Queue throttling and controls](develop/throttling.md)
* [Rate limiting](develop/rate-limiting.md)
* [Batch enqueue and batches](develop/batches.md)
* [Dead letters](develop/dead-letters.md)
* [Payload encryption](develop/encryption.md)
* [Middleware and request context](develop/middleware.md)
* [Request context](develop/request-context.md)
* [Schedules](develop/schedules.md)
* [Alerts](develop/alerts.md)
* [Comparisons](develop/comparisons.md)

## Workflows

* [Durable workflows](develop/workflows/README.md)
* [Parallel, sequence and after](develop/workflows/composition.md)
* [Retries, timeouts, heartbeats](develop/workflows/failures.md)
* [Sagas and compensation](develop/workflows/sagas.md)
* [Signals and timers](develop/workflows/signals-timers.md)
* [Queries and client reads](develop/workflows/queries.md)
* [Conditions, children, continue-as-new](develop/workflows/constructs.md)
* [Scopes, updates, change gates](develop/workflows/scopes-updates.md)
* [Operating runs](develop/workflows/operations.md)
* [Coming next](develop/workflows/coming.md)

## Troubleshooting

* [Find a symptom](troubleshooting/README.md)
* [The server will not start](troubleshooting/server-start.md)
* [Sign-in and access](troubleshooting/access.md)
* [Slow, or out of capacity](troubleshooting/capacity.md)
* [Recovery](troubleshooting/recovery.md)
* [Workers](troubleshooting/workers.md)

## Good practice

* [How-to guides](how-to/README.md)
* [Best practices](best-practices.md)

## Reference

* [Overview](reference/README.md)
* [Configuration](reference/configuration.md)
* [REST API](reference/rest-api.md)
* [Command line](reference/cli.md)
* [Error codes](reference/errors.md)
* [JQ error codes](reference/error-codes.md)
* [Roles and permissions](reference/roles.md)
* [Feature matrix](reference/feature-matrix.md)
* [Pro features index](reference/pro-index.md)

## Maintainers

* [Monorepo and local development](local-development.md)
* [SDK publishing](maintainers/sdk-publishing.md)
* [Recovery drill](runbooks/recovery-drill.md)
