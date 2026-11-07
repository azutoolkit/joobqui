# Self-hosted server

A self-hosted JoobQUI is one binary, `joobqui-selfhosted` (`./joobqui` inside the image), with PostgreSQL and Redis
beside it. The [Quickstart](/quickstart) runs it with Docker Compose; the full walkthrough is
[Deploy self-hosted JoobQUI](https://github.com/azutoolkit/joobqui/blob/master/docs/how-to/deploy-licensed-self-hosted.md).

## What it needs

| Setting | Why |
|---|---|
| `DATABASE_URL` | PostgreSQL: accounts, API tokens, the audit log, notification channels. The database must exist; tables and migrations are applied at start (and by every command-line task). |
| `SESSION_SECRET` | Signs and encrypts the session cookies. With `CRYSTAL_ENV=production` the server refuses to start unless it is at least 32 characters and not one character repeated (`openssl rand -hex 32`). Changing it signs everybody out. |
| `REDIS_URL` (or `REDIS_HOST`, `REDIS_PORT`, `REDIS_PASS`) | JoobQ's data, the live stream, session revocations, throttles, leases, schedule state. Redis 6.2 or newer; no Sentinel or Cluster. Over TLS (`rediss://`) the certificate chain is checked, not the server name. |
| `JOOBQUI_LICENSE_FILE` or `JOOBQUI_LICENSE` | The deployment licence (`jq_lic_...`) from the portal ([Licences and deployments](/control-plane/deployments)). Setting both stops the start. See [Licence and Pro key](./licence.md). |
| `JOOBQUI_PUBLIC_ORIGIN` | The HTTPS origin people and workers reach the deployment at; it overrides the origin in the licence key. |
| `JOOBQUI_SDK_TOKEN` (or `_FILE`) | The bearer token every SDK worker and producer sends. Without it the gateway answers `503 sdk_token_not_configured`. In production a token shorter than 32 characters stops the start. |
| `CRYSTAL_ENV=production` | Loads `config/joobq.production.yml`, adds HSTS and turns on the start-up checks. Set it on every real deployment. |

Every other variable is in [Configuration](/reference/configuration). Secrets can be files: `NAME_FILE=/run/secrets/name`
works for `DATABASE_URL`, `SESSION_SECRET`, `REDIS_URL`, `JOOBQUI_LICENSE`, `JOOBQUI_SAAS_CLIENT_SECRET` and
`JOOBQUI_SDK_TOKEN`.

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

## First admin and users

Sign-up is closed by default (`JOOBQUI_SIGNUP=closed`). Make the first account from the command line, with the same
environment as the server; the first account is an admin:

```sh
./joobqui accounts:create admin@example.com admin            # password from JOOBQUI_ACCOUNT_PASSWORD, or asked twice
./joobqui invites:create 7 --role operator                    # a one-use sign-up invite code
```

See [Accounts, SSO, 2FA, roles](./access.md) and [Command line](/reference/cli).

## Health

`GET /joobq/health/check` (and `HEAD`) is public and is what a load balancer should check; every other path under
`/joobq` answers `404`. `GET /api/v1/capabilities` (public) says what this server can do, including `features.pro`.
