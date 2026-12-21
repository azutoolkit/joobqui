# Unattended install

A server started by a pipeline or an orchestrator has nobody to read a setup code. Give it its connections in its
environment and it shows no setup page at all.

A server that never shows the setup page generates its secrets itself at its first start (`SESSION_SECRET`,
`JOOBQUI_SECRETS_KEY`, `JOOBQUI_PAYLOAD_KEYS` unless you set one) and keeps them encrypted in `/data`, as the page
would. That is enough for one instance with a volume. Several instances that do not share `/data`, or a server without
a writable `/data`, need them from you:

| What | How |
|---|---|
| The connections | `DATABASE_URL` (required) and `REDIS_URL` (or `REDIS_HOST`; the default is `localhost:6379`) |
| The public address | `JOOBQUI_PUBLIC_URL` |
| The session secret | `SESSION_SECRET`: 32 characters or more (`openssl rand -hex 32`). Without it, and without a writable `/data` to keep a generated one in, the server does not start. |
| The key for stored secrets | `JOOBQUI_SECRETS_KEY`: its own random value (`openssl rand -hex 32`). Two-factor authentication cannot be turned on without it. |
| The job payload key | `JOOBQUI_PAYLOAD_KEYS`, only if your jobs encrypt their arguments. See [Secrets](../secrets.md). |

Generate each secret once and keep it in your secret manager: changing one later signs everybody out or makes what it
sealed unreadable.

## 1. Start the server

```sh
docker run -d --name joobqui -p 127.0.0.1:4000:4000 -v joobqui-data:/data \
  -v "$PWD/secrets:/run/secrets:ro" \
  -e JOOBQUI_PUBLIC_URL=https://jobs.example.com \
  -e DATABASE_URL_FILE=/run/secrets/database_url \
  -e REDIS_URL_FILE=/run/secrets/redis_url \
  -e SESSION_SECRET_FILE=/run/secrets/session_secret \
  -e JOOBQUI_SECRETS_KEY \
  -e JOOBQUI_SETUP=off \
  ghcr.io/azutoolkit/joobqui-selfhosted:vX.Y.Z
```

`-e JOOBQUI_SECRETS_KEY` without a value passes the variable from the shell that runs the command, so the key is not
written in the command line.

The server applies the migrations and starts. It asks nobody for anything, and it makes no outbound call to JoobQ.

- Pass the connections and the secrets as files or secrets, not in a command line or a committed file.
- A setting given in the environment is shown in the console as **set by environment** and cannot be changed there.
- With `JOOBQUI_SETUP=off` the server never opens the setup page: it starts from its environment alone. Without it, a
  server whose environment names neither PostgreSQL nor Redis opens the setup page and waits for somebody.
- A missing or short `SESSION_SECRET` stops the start with one line saying so.

## 2. Make the first admin and the SDK token

Nobody can sign in yet: a new server has no accounts. Run the tasks of [First sign-in](./first-steps.md); both can be
part of the same pipeline:

```sh
docker exec -e JOOBQUI_ACCOUNT_PASSWORD="$ADMIN_PASSWORD" joobqui ./joobqui accounts:create admin@example.com admin
```

The SDK token can be an environment variable from the start (`JOOBQUI_SDK_TOKEN_FILE`, at least 32 characters).

## Several instances

Instances started together do not race: the first takes the migration lock in PostgreSQL and the others wait for it.
Give every instance the same connections and the same secrets. See
[Scale the server](../scale/README.md#several-instances-of-one-server).

## Check it worked

```sh
docker exec joobqui ./joobqui doctor
```

prints `{"status":"ok","database":true,"redis":true,"session":true}` and exits with status 0. If it does not, see
[The server will not start](../../troubleshooting/server-start.md).
