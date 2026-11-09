# Self-hosted server

A self-hosted JoobQUI is one binary, `joobqui-selfhosted` (`./joobqui` inside the image), with PostgreSQL and Redis
beside it. The [Quickstart](/quickstart) runs it with Docker Compose; every variable is in
[Configuration](/reference/configuration).

<Screenshot name="overview" alt="The console's Overview page: active workflows, jobs per second, failed jobs, worker nodes, p99 latency, throughput and latency charts." caption="The console a self-hosted server serves at /ui/ (mock data)." />

## The Compose deployment

The deployment bundle's `selfhosted.compose.yml`, the file the [Quickstart](/quickstart) runs. Its only input is
`POSTGRES_PASSWORD` (in `deploy/.env`); the server is given nothing but its `/data` volume and the addresses its setup
page offers.

```mermaid
flowchart TB
  people["People and SDK workers"] -- "HTTPS :443" --> caddy["caddy · profile https<br/>Let's Encrypt certificate<br/>round robin, checks /joobq/health/check"]
  caddy -- ":4000" --> app["app × JOOBQUI_SELF_HOSTED_REPLICAS<br/>./joobqui · read-only, no capabilities<br/>migrates at start"]
  app --> postgres[("postgres 17<br/>volume selfhosted_postgres")]
  app --> redis[("redis 7.4<br/>appendonly, noeviction")]
  worker["worker · profile worker<br/>example Python SDK worker"] -- "http://app:4000 · SDK token" --> app
  joinworker["join-worker · profile join-worker<br/>./joobqui --worker with a join token"] -- "HTTPS · join token" --> caddy
  joinworker --> redis
  data[("volume selfhosted_data at /data<br/>licence, connections, generated secrets")] -.-> app
```

<p class="diagram-caption">The services of the Compose file. PostgreSQL and Redis are on an internal network that only
the server and the join worker reach. Without <code>https</code>, put your own TLS proxy in front of the app ports
(loopback 4100 to 4109).</p>

## First start: the setup page

With nothing configured, the server needs only a volume for its settings:

```sh
docker run -d -p 4000:4000 -v joobqui-data:/data ghcr.io/azutoolkit/joobqui-selfhosted:latest
```

1. It prints a one-time setup code in its log ("JoobQ is not set up yet ...") and serves a setup page. The code changes
   on every restart until setup is finished.
2. Open the server at its HTTPS address and enter the code. The setup page itself is plain HTTP: put a TLS proxy in
   front, or open it only from a trusted network.
3. Enter the public address (`https://...`) and choose **Sign in with JoobQ**: the page shows a short code. An admin of
   an organization with a paid self-hosted licence approves it at app.joobq.io (**Open JoobQ**). The server fetches its
   licence itself; no key is copied or pasted. Only approve a code your own server shows you.
4. Enter Redis and PostgreSQL (**Test connections** checks them), then **Save and start**. Under the Compose file
   both are filled in already (`JOOBQUI_SETUP_SUGGEST_REDIS_URL`, `JOOBQUI_SETUP_SUGGEST_DATABASE_URL`, never with a
   password): type the PostgreSQL password. The server saves everything encrypted in
   `/data/joobqui.conf` (with its key `joobqui.key` beside it, or `JOOBQUI_BOOTSTRAP_KEY`), generates `SESSION_SECRET`,
   `JOOBQUI_SECRETS_KEY` and `JOOBQUI_PAYLOAD_KEYS` itself, and restarts into the console.

Afterwards an admin changes the settings on the console's **Settings** page (see
[Settings in the console](./configuration.md)). Environment variables still work and always win over saved values: the
page shows them as set by the environment. A server configured entirely by its environment still opens the setup page
once, only to connect; with `JOOBQUI_ENROLLMENT_TOKEN` it connects
itself and shows no setup page at all (see [Licence and Pro key](./licence.md)). `JOOBQUI_SETUP=off` skips the setup page;
a server without a licence then refuses to start and says how to connect it.

## What it needs

| What | Why |
|---|---|
| A volume at `/data` (`JOOBQUI_DATA_DIR`) | The settings the setup page saves, encrypted: the licence from **Sign in with JoobQ**, the connections, the public address and the secrets the server generates. Back it up with the database. See [Upgrading and backups](./upgrading.md#backups). |
| PostgreSQL | Accounts, API tokens, the audit log, notification channels and the console's settings. The database must exist; tables and migrations are applied at start (and by every command-line task). Entered on the setup page. |
| Redis 6.2 or newer | JoobQ's data, the live stream, session revocations, throttles, leases, schedule state. No Sentinel or Cluster; over TLS (`rediss://`) the certificate chain is checked, not the server name. Entered on the setup page. |

Everything else is set on the console's **Settings** page ([Settings in the console](./configuration.md)), among it the
**SDK gateway token** (Settings → Security) that every SDK worker and producer sends: until it is set the gateway
answers `503 sdk_token_not_configured`. Each setting is also an environment variable that, when set, wins over the
saved value: see [Configuration](/reference/configuration). The image sets `CRYSTAL_ENV=production` (the production
start-up checks, HSTS). Secrets can be files: `NAME_FILE=/run/secrets/name` works for `DATABASE_URL`, `SESSION_SECRET`,
`REDIS_URL` and `JOOBQUI_SDK_TOKEN`.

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

Members of the organization the server is connected to sign in with **Sign in with JoobQ**, with their portal role; no
account has to be made for them. Local accounts work beside it. Sign-up is closed by default (`JOOBQUI_SIGNUP=closed`):
make the first local account from the command line, with the same environment as the server; the first account is an
admin:

```sh
./joobqui accounts:create admin@example.com admin            # password from JOOBQUI_ACCOUNT_PASSWORD, or asked twice
./joobqui invites:create 7 --role operator                    # a one-use sign-up invite code
```

See [Accounts, SSO, 2FA, roles](./access.md) and [Command line](/reference/cli).

## Health

`GET /joobq/health/check` (and `HEAD`) is public and is what a load balancer should check; every other path under
`/joobq` answers `404`. `GET /api/v1/capabilities` (public) says what this server can do, including `features.pro`.
