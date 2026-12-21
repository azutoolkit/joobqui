# The server will not start

A server that cannot start says why in one line and exits with status 1. Read the last lines of its log first
(`docker logs <container>`, or `docker compose ... logs app`), then find the line here.

```sh
./joobqui doctor
```

answers which of the three basics is wrong: `database`, `redis` or `session` (the session secret).

## "... failed and did not recover within 60 seconds"

**What you see.** `ERROR: applying the database migrations failed and did not recover within 60 seconds: ... Is
PostgreSQL (DATABASE_URL) and Redis (REDIS_HOST) reachable?`, after a minute of "trying again" lines.

**Why.** PostgreSQL or Redis did not answer. The text after the colon is the driver's own error: a refused connection,
a name that does not resolve, a failed login, a database that does not exist.

**What to do.**
1. From the server's host or container, check the address and the port the error names.
2. Check the database exists: the server creates tables, not the database.
3. For Redis over TLS, check `REDIS_CA_FILE` when the certificate is from a CA of your own, and that the host you connect to is a DNS name or IP address the certificate lists.
4. If the databases are only slow to come up, raise `JOOBQUI_BOOT_WAIT_SECONDS` (up to 3600).

## "the settings saved in the console could not be read from PostgreSQL"

PostgreSQL did not answer when the server read its saved settings, before anything else started. Same causes and steps
as above.

## "SESSION_SECRET is not set", "is ... characters long", "is not random"

In production the session secret must be at least 32 characters and not one repeated character.

- A server set up with the setup page generated one and keeps it in `/data`: this message then means the volume is not
  mounted, or a `SESSION_SECRET` in the environment overrides it with a weak value. Mount the volume, or set a proper
  value (`openssl rand -hex 32`).
- A server that got its connections from the environment and never showed the setup page generates one at its first
  start and keeps it in `/data` too. When `/data` cannot be written it stops with `SESSION_SECRET is not set and could
  not be generated: ... is not writable`: mount a writable volume there (or set `JOOBQUI_DATA_DIR`), or set
  `SESSION_SECRET` yourself. See [Unattended install](../operate/deploy/unattended.md).
- A command-line task (`accounts:create`, `invites:create` ...) run before the server ever started, or without its
  `/data` volume, has no secret to read and says so: start the server once, or run the task with the volume mounted.

## "DATABASE_URL is not set: ..."

**What you see.** `ERROR: DATABASE_URL is not set: the server keeps its accounts, API tokens and saved settings in
PostgreSQL, so nobody could sign in without it.` (or the same line for `migrate` and the account tasks).

**Why.** The server was started with `JOOBQUI_SETUP=off` and no PostgreSQL. JoobQUI keeps its accounts in PostgreSQL;
Redis (the one your JoobQ workers use) is not enough on its own. A `--worker` needs only Redis and is not stopped.

**What to do.** Set `DATABASE_URL` to a PostgreSQL database (an empty one is enough: the server creates its tables),
or remove `JOOBQUI_SETUP=off` so the setup page asks for it.

## It serves the setup page instead of the console

**What you see.** The log says "JoobQ is not set up yet" and the server serves only the setup page. `/readyz` answers
`503 {"status":"setup_required"}`.

**Why.** The server does not know where PostgreSQL is: its environment has no `DATABASE_URL` and nothing is saved in
`/data`. A Redis address in the environment (`REDIS_URL`, `REDIS_HOST`) is not enough on its own: the page then shows
it as set and asks only for PostgreSQL. It was never set up, or its `/data`
volume is new or was lost. The usual cause after a redeploy is a `/data` that is not a volume, so it went with the old
container.

**What to do.**
1. Check that `/data` is a mounted volume that outlives the container. The setup page and the log warn when it is not.
2. If the volume is still there, mount it again and restart: the server finds what it saved.
3. If it is lost, finish the setup page again with the same PostgreSQL and Redis. The accounts and the jobs are kept;
   the secrets the server generated are new. What that costs is in
   [Recovery](./recovery.md#the-data-volume-or-its-key-is-lost).

## The setup code is lost, or the setup page asks for it again

**What you see.** You no longer have the setup code, the page says "That is not the setup code", or after a while the
setup page asks for the code again.

**Why.** The code lives only in the running process: every start prints a new one, and the old one stops working. A
right code lets this browser in for 30 minutes; after that, enter the code again.

**What to do.** Read the current code in the log (`docker compose ... logs app`, or `docker logs <container>`; look for
"JoobQ is not set up yet"). Restarting the server prints a new code. After 20 wrong tries in a minute the page asks you
to wait a minute.

## The setup page does not save

**What you see.** **Save and start** stays on the form and names what needs attention, or the page waits on "The
server is restarting".

| The page says | Fix |
|---|---|
| "Enter the https address people will open the console at" | The public address must start with `https://` and name a host. `http://` is refused. |
| "Enter only the scheme and host (and port), without a path" | Remove the path, the query and any user name from the public address. |
| A line under **Redis** or **PostgreSQL** | It is the connection test's own answer: unreachable, a failed login, a failed TLS check, a Redis older than 6.2, a URL that does not start with `postgres://`. **Test connections** shows the same without saving. The database must exist: the server creates tables, not the database. |
| "... cannot be written" or "... is not writable" | Mount a volume at `/data`, or set `JOOBQUI_DATA_DIR` to a directory the server's user (UID 10001 in the image) can write, and restart. |
| "The server did not come back within two minutes" | The settings are saved. Read the server's log for the line that stopped the start, then reload the page. |

## "cannot be opened with this key" or "its key is missing"

The settings file on the data volume cannot be decrypted: see
[Recovery](./recovery.md#the-data-volume-or-its-key-is-lost).

## An `ERROR:` line about a setting

A production server checks its settings before it listens and refuses these:

| The line names | Fix |
|---|---|
| `JOOBQUI_REQUIRE_EMAIL_VERIFICATION` | It is on, but mail is not configured, so nobody could ever confirm an address. Set `SMTP_HOST`, `SMTP_USERNAME` and `JOOBQUI_PUBLIC_URL`, or turn it off. |
| `JOOBQUI_SDK_TOKEN` "too weak for production" | Use 32 characters or more (`openssl rand -hex 32`). |
| `JOOBQUI_PAYLOAD_KEYS` | The value is malformed. It is a comma-separated list of `id:key`, each key 32 bytes as 64 hex digits or base64. |
| `JOOBQUI_WORKFLOW_ARCHIVE_DIR` | The directory cannot be created or written by the server's user (UID 10001 in the image). |
| A `NAME_FILE` variable | The file does not exist or cannot be read by the server's user. |

A setting saved in the console never stops a start: the server leaves out as little as it can, says so in the log and
shows a red **saved but not applied** banner on the Settings page.

## `WARNING:` lines at start

The server starts, but something is missing:

| Warning | Meaning | Fix |
|---|---|---|
| `JOOBQUI_CLIENT_IP_HEADER is not set` | Behind a proxy, every visitor counts as one client for the rate limits | [TLS and proxies](../operate/deploy/proxy.md#the-client-address) |
| `SMTP_HOST, SMTP_USERNAME or JOOBQUI_PUBLIC_URL is not set` | Password-reset mail cannot be sent | **Settings → Mail** |
| `JOOBQUI_SDK_TOKEN is not set` | The SDK gateway answers `503` | **Settings → Security** |
| `these saved settings cannot be opened with the current JOOBQUI_SECRETS_KEY` | The secrets key changed; the named secret settings are ignored | Save them again: see [Secrets](../operate/secrets.md#do-not-rotate-the-secrets-key) |

## The container restarts in a loop, or is unhealthy

- **Restarting**: it exits at start. The reason is the last `ERROR:` line of the previous run
  (`docker logs --tail 20 <container>`).
- **Unhealthy but running**: the image checks `GET /healthz` on port 4000 (`PORT`), which only says the process answers. It stays
  healthy during the setup wizard. `GET /readyz` is the one that waits for Redis, PostgreSQL and the migrations: it answers
  `503` with an `ok`/`fail` per dependency until they do.
- **Exit status 3 on stop**: a shutdown step failed or ran out of time. The log names the step. Give the platform a
  stop timeout above 20 seconds.
