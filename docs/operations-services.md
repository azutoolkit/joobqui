---
description: >-
  Creator architecture and runbook for joobqui-agent (src/operations_agent.cr) —
  how Operations::Gate verifies 30-second signed Authly grants and exposes
  Api::Server inside a customer VPC.
icon: network-wired
---

# 🛡️ Private Operations Agent (`joobqui-agent`) Internals

The SaaS app is the single console. Its identity, membership, environment
selection, token revocation and audit live in `src/services/control_plane/`. The full
operational API remains in `src/services/api/`, started by `src/operations_agent.cr`.
Run one service per organization/environment, beside the workers that own its
Redis data, workflow code, encryption keys and archive files.

```mermaid
flowchart LR
    Browser["Operator Browser"] --> SaaS["SaaS Control Plane (/ui/ and /v1)"]
    SaaS -->|"30s Signed Grant · HTTPS"| Agent["joobqui-agent (Operations::Gate)"]
    Agent --> Redis[("Redis · Workers · Archive")]
```

The browser receives neither the private service address nor its secret. Each
SaaS request is authorized for the organization, environment and current role,
then signed for that exact HTTP method, target and body. Grants expire after
30 seconds and cannot be replayed within one service process. Keep one active
service process per mapping; a shared replay ledger is required before load
balancing replicas under one secret. TLS verifies the service certificate.
WebSockets use the same scope, enforce the browser origin, and recheck SaaS
session/membership/environment access every five seconds. SaaS records intent
and outcome for operational mutations. Operational requests are never retried
automatically; inspect state if a network error leaves an outcome uncertain.

## Provision

1. Build `shards build joobqui joobqui-agent joobqui-worker`, or use the default
   `Dockerfile` for SaaS and `Dockerfile.agent` for the operations service.
2. With the normal SaaS database/encryption configuration, register an environment:

   ```sh
   bin/joobqui register-service ORGANIZATION_UUID production 'Production'
   ```

   Keep the returned organization/environment IDs. An existing environment can
   be used instead. Registration starts pending; service reachability is shown
   by the fleet and operational pages after configuration.
3. Generate a different private service secret for each environment:

   ```sh
   umask 077
   openssl rand -hex 32 > operations-secret
   ```

4. On SaaS, set `JOOBQUI_OPERATIONS_SERVICES_FILE` to an operator-owned JSON file:

   ```json
   [{
     "organization_id": "ORGANIZATION_UUID",
     "environment_id": "ENVIRONMENT_UUID",
     "origin": "https://operations.internal:4445",
     "secret_file": "/run/secrets/operations-secret"
   }]
   ```

   Only deployment operators can configure destinations. Browser/API requests
   cannot choose URLs. Mount your private CA into SaaS and set `SSL_CERT_FILE`
   when the service certificate is not issued by a public CA. Restart SaaS
   after changing mappings or secrets.
5. On the private service, configure:

   ```sh
   JOOBQUI_OPERATIONS_ORGANIZATION_ID=ORGANIZATION_UUID
   JOOBQUI_OPERATIONS_ENVIRONMENT_ID=ENVIRONMENT_UUID
   JOOBQUI_OPERATIONS_SECRET_FILE=/run/secrets/operations-secret
   DATABASE_URL_FILE=/run/secrets/operations-database-url
   SESSION_SECRET_FILE=/run/secrets/operations-session-secret
   JOOBQUI_SECRETS_KEY_FILE=/run/secrets/notification-encryption-key
   REDIS_URL_FILE=/run/secrets/worker-redis-url
   HOST=0.0.0.0
   PORT=4445
   SSL_CERT=/run/secrets/operations-cert.pem
   SSL_KEY=/run/secrets/operations-key.pem
   SSL_CA=/run/secrets/private-ca.pem
   CRYSTAL_ENV=production
   ```

   `SESSION_SECRET` is a random 32+ character value required by the existing
   runtime; no local browser login is exposed. Use the existing operational
   PostgreSQL database and notification encryption key when migrating.
   Bind/firewall this service to the SaaS private network. Run `bin/joobqui-agent`.
   For a same-machine setup, bind `HOST=127.0.0.1` instead.
6. Share the same JoobQ configuration and job/workflow registrations as your
   existing backend. Start queue workers with `bin/joobqui-worker --worker`.
   Workflow workers remain separate. Select the environment in the SaaS header.

The launcher in [local development](local-development.md) provisions all of
this automatically with loopback HTTPS, sample workers and isolated Redis.

## Feature/configuration parity

The service instantiates the existing API resources, presenters, role checks,
redaction, alert delivery, retention and live stream. SaaS mounts the existing
operational pages/components inside its shell. Queues, jobs, dead letters,
JoobQ/workflow schedules, full workflow lifecycle, graphs, history, bulk actions,
search attributes, worker builds, archives, alerts, channels and exports use
their original implementations. Account/security/access/audit pages use SaaS
identity and organization scope. The private service rejects local account,
token, MFA, OAuth, sign-in and static UI routes.

Optional functions still require their original configuration:

- Keep custom job/workflow registrations in the agent build when they are
  needed for schedules, replay or migration. Redis alone cannot supply code.
- Mount the existing archive at `JOOBQUI_WORKFLOW_ARCHIVE_DIR`; preserve the
  retention/archive settings and file permissions.
- Enable the workflow scheduler on an appropriate worker/service with
  `JOOBQUI_WORKFLOW_SCHEDULER=true`; configure search attributes as before.
- Keep notification provider credentials and encryption keys on the service.
- Preserve payload encryption keys across producers, workers and the service.

The direct-Redis `/v1/environments/:id/...` APIs remain compatible. Full console
controls require a private service mapping. The direct Redis connection wizard
is retained for that API use; it cannot install an operations service.
