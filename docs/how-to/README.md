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

**How-To Guides** are goal-oriented recipes for real-world engineering and operational tasks. Each guide gives you both the **Console UI** steps and the exact **HTTP API / CLI / Crystal** commands.

<table data-view="cards">
  <thead>
    <tr>
      <th>Guide</th>
      <th>Goal</th>
      <th data-card-target data-type="content-ref">Open Guide</th>
    </tr>
  </thead>
  <tbody>
    <tr>
      <td><strong>Connect Your Workers & Environment</strong></td>
      <td>Wire up the Private Operations Service (<code>joobqui-agent</code>) or Direct TLS/ACL Redis with Crystal metadata publishers.</td>
      <td><a href="connect-your-environment.md">connect-your-environment.md</a></td>
    </tr>
    <tr>
      <td><strong>Triage, Redrive & Export Dead Letters</strong></td>
      <td>Pause a failing queue, export CSV/JSON incident snapshots, and safely re-drive single or bulk dead letters.</td>
      <td><a href="triage-and-redrive-dead-letters.md">triage-and-redrive-dead-letters.md</a></td>
    </tr>
    <tr>
      <td><strong>Operate Workflows in Production</strong></td>
      <td>Filter by search attributes, send signals and validated updates, cancel isolated scopes, run bulk dry runs, and replay archives.</td>
      <td><a href="operate-workflows-in-production.md">operate-workflows-in-production.md</a></td>
    </tr>
    <tr>
      <td><strong>Roll Out Worker Builds with Zero Downtime</strong></td>
      <td>Version worker deployments with <code>JOOBQ_PRO_BUILD_ID</code>, promote default sets, drain in-flight runs, and retire old builds.</td>
      <td><a href="zero-downtime-worker-builds.md">zero-downtime-worker-builds.md</a></td>
    </tr>
    <tr>
      <td><strong>Encrypt Sensitive Job Fields at Rest</strong></td>
      <td>Seal PII in Redis and dead letters using <code>encrypted_property</code> and <code>JOOBQUI_PAYLOAD_KEYS</code>, and rotate keys safely.</td>
      <td><a href="seal-sensitive-job-payloads.md">seal-sensitive-job-payloads.md</a></td>
    </tr>
    <tr>
      <td><strong>Configure RBAC, API Tokens, 2FA & OIDC SSO</strong></td>
      <td>Manage <code>viewer</code>, <code>operator</code>, and <code>admin</code> roles, issue bearer tokens, enforce TOTP MFA, and connect OIDC providers.</td>
      <td><a href="configure-rbac-sso-and-mfa.md">configure-rbac-sso-and-mfa.md</a></td>
    </tr>
    <tr>
      <td><strong>Deploy Self-Hosted JoobQUI and Connect Your Workers</strong></td>
      <td>Buy a licence on app.joobq.io, deploy <code>joobqui-selfhosted</code> with Docker Compose, create the first admin, and connect your first worker in any of 9 languages.</td>
      <td><a href="deploy-licensed-self-hosted.md">deploy-licensed-self-hosted.md</a></td>
    </tr>
  </tbody>
</table>
