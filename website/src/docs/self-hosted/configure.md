---
description: The settings a self-hosted server needs, secrets as files, and the commands to check and start it.
---

# Configure the server

*Self-hosted · JoobQUI*

The server reads its settings from the process environment; it does not load a `.env` file itself (the Compose file
passes them). `deploy/selfhosted.env.example` lists every variable with its default, and
[Configuration and environment variables](/docs/reference/configuration-and-env-vars) explains each one.

## What it needs

| Setting | Why |
| --- | --- |
| `DATABASE_URL` | PostgreSQL: accounts, API tokens, the audit log, notification channels. The database must exist; tables and migrations are applied at start (and by every command-line task). |
| `SESSION_SECRET` | Signs and encrypts the session cookies. With `CRYSTAL_ENV=production` the server refuses to start unless it is at least 32 characters and not one character repeated (`openssl rand -hex 32`). Changing it signs everybody out. |
| `REDIS_URL` (or `REDIS_HOST`, `REDIS_PORT`, `REDIS_PASS`) | JoobQ's data, the live stream, session revocations, throttles, leases, schedule state. Redis 6.2 or newer; `noeviction` or a `volatile-*` policy. No Sentinel or Cluster. |
| `JOOBQUI_LICENSE_FILE` or `JOOBQUI_LICENSE` | The deployment licence (`jq_lic_...`). Setting both stops the start. See [Install the licence and the Pro key](licence.md). |
| `JOOBQUI_PUBLIC_ORIGIN` | The HTTPS origin people and workers reach the deployment at; it overrides the origin in the licence key. |
| `JOOBQUI_SDK_TOKEN` (or `_FILE`) | The bearer token every SDK worker and producer sends. Without it the gateway answers `503 sdk_token_not_configured`. In production a token shorter than 32 characters stops the start. |
| `CRYSTAL_ENV=production` | Loads `config/joobq.production.yml`, adds HSTS and turns on the start-up checks. Set it on every real deployment. |

Secrets can be files: `NAME_FILE=/run/secrets/name` works for `DATABASE_URL`, `SESSION_SECRET`, `REDIS_URL`,
`JOOBQUI_LICENSE`, `JOOBQUI_SAAS_CLIENT_SECRET` and `JOOBQUI_SDK_TOKEN`.

Over TLS (`rediss://` or `REDIS_TLS=true`) the server checks the Redis certificate's chain against the system's
authorities or `REDIS_CA_FILE`, but not the server's host name: point `REDIS_CA_FILE` at an authority that signs only
your Redis if that matters.

## Start, check, stop

```sh
./joobqui migrate        # apply the migrations and exit (the server also does it at start)
./joobqui                # run the server
./joobqui doctor         # check the database, Redis, the session secret and the licence
./joobqui license:status # the licence: eligible, status, tier, seats, paid_until
```

Start-up retries the migrations and the event stream for `JOOBQUI_BOOT_WAIT_SECONDS` (60 by default) while PostgreSQL
or Redis does not answer; then it prints one line naming what failed and exits with status 1. On SIGINT or SIGTERM the
server stops its background work and the workflow engine before JoobQ, gives its leader leases back so another instance
takes over at once, and exits with status 3 when a step failed or ran out of time.

## Health

`GET /joobq/health/check` (and `HEAD`) is public and is what a load balancer should check; every other path under `/joobq`
answers `404`. `GET /api/v1/capabilities` (public) says what this server can do, including `features.pro`.

## People and sign-in

Sign-up is closed by default (`JOOBQUI_SIGNUP=closed`; `invite` needs a one-use code, `open` lets anyone in as a viewer).
Accounts, roles, API tokens, two-factor authentication and OpenID Connect single sign-on are in
[Configure RBAC, SSO and MFA](/docs/how-to/configure-rbac-sso-and-mfa); behind a reverse proxy set
`JOOBQUI_CLIENT_IP_HEADER`, or every visitor counts as one client for the sign-in rate limits. Sealing job fields with
`JOOBQUI_PAYLOAD_KEYS` is in [Seal sensitive job payloads](/docs/how-to/seal-sensitive-job-payloads).
