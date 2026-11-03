# Table of contents

* [👋 Welcome to JoobQUI](README.md)

## 🚀 Get Started (Tutorials)

* [Get Started Overview](tutorials/README.md)
  * [1. Quickstart: Connect Your App & Run Your First Job](tutorials/01-first-10-minutes.md)
  * [2. Build a Durable Workflow & Saga in Your App](tutorials/02-your-first-durable-workflow.md)
  * [3. Automate Schedules & Production Alerting](tutorials/03-schedules-and-alerts.md)

## 🛠️ Develop & Integrate (How-To Guides)

* [Integration & Operations Guides](how-to/README.md)
  * [Connect Your Application & Redis Environment](how-to/connect-your-environment.md)
  * [Integrate Workflows: Signals, Updates, Scopes & Replay](how-to/operate-workflows-in-production.md)
  * [Version Workflows & Roll Out Worker Builds Safely](how-to/zero-downtime-worker-builds.md)
  * [Encrypt Sensitive Application Payloads (End-to-End)](how-to/seal-sensitive-job-payloads.md)
  * [Triage, Redrive & Export Dead-Letter Jobs](how-to/triage-and-redrive-dead-letters.md)
  * [Configure Team RBAC, OIDC SSO, 2FA & API Tokens](how-to/configure-rbac-sso-and-mfa.md)
  * [Deploy Self-Hosted JoobQUI in Your VPC](how-to/deploy-licensed-self-hosted.md)

## 💡 Core Concepts (Explanation)

* [Core Concepts Overview](explanation/README.md)
  * [JoobQUI Product Architecture & Deployment Topologies](explanation/architecture-and-deployment-models.md)
  * [Durable Execution, Event History & Saga Compensations](explanation/workflow-execution-and-sagas.md)
  * [Zero-Trust Security, Cryptographic Grants & Data Privacy](explanation/security-audit-and-redaction.md)

## 📖 SDK, API & Product Reference

* [Reference Overview](reference/README.md)
  * [Crystal Worker SDK & CLI Reference](reference/cli-and-worker-sdk.md)
  * [REST API, WebSockets, Metrics & Webhooks](reference/api-and-webhooks.md)
  * [Environment Variables & Worker YAML Reference](reference/configuration-and-env-vars.md)
  * [Console Capabilities & RBAC Permissions Matrix](reference/console-and-rbac-matrix.md)

## 🏗️ Creator & Platform Architecture (Internal)

* [Product Monorepo & Local Multi-Stack Architecture](local-development.md)
* [SaaS Control-Plane Architecture & Operations](control-plane-operations.md)
* [Multi-Tenant Gateway, Fleet Telemetry & Redis Isolation](tenant-operations.md)
* [Private Operations Agent (`joobqui-agent`) Internals](operations-services.md)
* [Self-Hosted Licensing & Entitlement Engine (`LicensedGate`)](paid-self-hosted.md)
