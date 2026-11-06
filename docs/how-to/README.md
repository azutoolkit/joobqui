---
description: >-
  Practical, step-by-step recipes for connecting environments, triaging
  incidents, rolling out worker builds, and securing your deployment.
icon: screwdriver-wrench
layout:
  title:
    visible: true
  description:
    visible: true
  tableOfContents:
    visible: true
  outline:
    visible: true
  pagination:
    visible: true
---

# 🛠️ How-To Guides

**How-To Guides** are goal-oriented recipes for real-world engineering and operational tasks.

| Guide | Goal |
| --- | --- |
| [Connect SDK workers](connect-your-environment.md) | Run a worker in Python, TypeScript, Ruby, Go, Rust, Java, PHP or .NET against the SDK gateway. |
| [Triage, redrive and export dead letters](triage-and-redrive-dead-letters.md) | Export a snapshot of failed jobs, then re-drive or purge them. |
| [Operate workflows in production](operate-workflows-in-production.md) | Filter runs, send signals and updates, cancel scopes, run bulk operations. |
| [Roll out worker builds](zero-downtime-worker-builds.md) | Version workflow workers with `JOOBQ_PRO_BUILD_ID`, promote and retire builds. |
| [Seal sensitive job payloads](seal-sensitive-job-payloads.md) | Encrypt fields at rest in Redis and dead letters. |
| [Configure RBAC, SSO and MFA](configure-rbac-sso-and-mfa.md) | Roles, single sign-on and two-factor authentication. |
| [Deploy self-hosted JoobQUI](deploy-licensed-self-hosted.md) | Run the server, its database and your first worker. |
| [Get a licence and connect your deployment](get-a-licence-and-connect.md) | Buy the licence on the portal and give the key to your server. |
