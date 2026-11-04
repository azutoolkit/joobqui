---
description: >-
  Command-line syntax for joobqui, joobqui-selfhosted, and joobqui-worker,
  including account provisioning, invite generation, and SDK generation tasks.
icon: terminal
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

# CLI Commands & Host Binaries

This reference covers the command-line interfaces for all JoobQUI binaries (`joobqui`, `joobqui-selfhosted`, `joobqui-worker`, and `joobqui-demo-worker`). Looking for Job and Workflow SDK syntax across Crystal, Python, TypeScript, Ruby, Go, Rust, Java, PHP, and .NET? See [Worker SDKs & Unified DSL](worker-sdk.md).

---

## 1. Binaries Overview

| Binary | Entrypoint | Purpose |
| :--- | :--- | :--- |
| `bin/joobqui` | `src/control.cr` | SaaS Control Plane HTTP server and administrative CLI (`ControlPlane::CLI`). |
| `bin/joobqui-selfhosted` | `src/self_hosted.cr` | Licensed Self-Hosted console server (`/api/v1`), Polyglot SDK Gateway (`/api/v1/sdk`), and account/SDK CLI (`JoobQUI::Cli`). |
| `bin/joobqui-worker` | `src/queue_worker.cr` | Runs JoobQ queues and YAML schedules (`--worker`); serves no HTTP. |
| `bin/joobqui-demo-worker` | `src/demo_worker.cr` | Runs sample `joobq-pro` workflows (`smoke-test`, `order-fulfilment`, `ledger-close`). |

---

## 2. Command-Line Tasks Reference

{% tabs %}
{% tab title="🏠 Self-Hosted CLI (bin/joobqui-selfhosted)" %}
Any first argument containing a colon (`task:name`) runs as a one-off CLI task instead of starting the HTTP server, applies pending migrations first, and writes an audit row with actor `cli:<os-user>`:

{% code title="bin/joobqui-selfhosted Commands" lineNumbers="true" %}
```sh
# Create an account (reads JOOBQUI_ACCOUNT_PASSWORD or prompts twice; first account is admin, later ones operator)
bin/joobqui-selfhosted accounts:create <EMAIL> <USERNAME> [--role viewer|operator|admin]

# Change an existing account's role and immediately end its active sessions
bin/joobqui-selfhosted accounts:role <EMAIL> <viewer|operator|admin>

# Permanently erase an account (deactivates, ends sessions, revokes tokens, rewrites PII to erased-<id>@invalid)
bin/joobqui-selfhosted accounts:erase <EMAIL> --yes

# Remove an account's TOTP 2FA, end its sessions, and revoke all API tokens it created
bin/joobqui-selfhosted accounts:mfa:reset <EMAIL>

# Generate a single-use sign-up invite code valid for DAYS (1..365, default 7)
bin/joobqui-selfhosted invites:create [DAYS] [--role viewer|operator|admin]

# Export the Polyglot SDK Gateway OpenAPI 3.1 contract to openapi/joobq-sdk.openapi.json
bin/joobqui-selfhosted sdk:openapi

# Generate all 8 polyglot worker SDKs from templates/sdks/ into sdks/
bin/joobqui-selfhosted sdk:generate
```
{% endcode %}

{% hint style="info" %}
Any unknown `task:name` argument prints the usage message and exits with status `1`—it never accidentally starts the HTTP server.
{% endhint %}
{% endtab %}

{% tab title="☁️ SaaS Control Plane CLI (bin/joobqui)" %}
All commands (except `version` and `healthcheck`) require `DATABASE_URL`, `JOOBQUI_ENCRYPTION_KEYS`, and `JOOBQUI_METRICS_TOKEN` (or their `_FILE` equivalents).

{% code title="bin/joobqui Commands" lineNumbers="true" %}
```sh
# Start the SaaS Control Plane HTTP server (default when no argument is given)
bin/joobqui serve

# Run pending CQL control-plane database migrations
bin/joobqui migrate

# Verify configuration, PostgreSQL connectivity, and migration readiness (JSON output)
bin/joobqui doctor

# Print JoobQUI, Azu, and Crystal versions as JSON
bin/joobqui version

# Probe local HTTP health (/health/live on 127.0.0.1:$PORT)
bin/joobqui healthcheck

# Create the initial organization and admin user (reads JOOBQUI_BOOTSTRAP_PASSWORD[_FILE], 12..72 bytes)
bin/joobqui bootstrap <ORG_SLUG> <ORG_NAME> <ADMIN_EMAIL> <ADMIN_USERNAME>

# Add or update an organization member's role (reads JOOBQUI_BOOTSTRAP_PASSWORD[_FILE] if creating account)
bin/joobqui member-add <ORGANIZATION_UUID> <EMAIL> <USERNAME> <viewer|operator|admin>

# Reset an account's password and revoke all its sessions and tokens (reads JOOBQUI_RESET_PASSWORD[_FILE])
bin/joobqui account-password <ACCOUNT_ID>

# Remove an account's MFA factors/recovery codes and revoke its credentials (requires Authly)
bin/joobqui account-mfa-reset <ACCOUNT_ID>

# Emergency: revoke ALL browser sessions, API tokens, and licensed tokens across all organizations
bin/joobqui sessions-revoke-all
```
{% endcode %}
{% endtab %}
{% endtabs %}
