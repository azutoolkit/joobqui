# Unattended install

A server started by a pipeline or an orchestrator has nobody to read a setup code. Give it its connections in its
environment and it shows no setup page at all.

| What | How |
|---|---|
| The connections | `DATABASE_URL` and `REDIS_URL` (or `REDIS_HOST`) |
| The public address | `JOOBQUI_PUBLIC_URL` |
| The secrets | `SESSION_SECRET` (and, if you want to hold them yourself, `JOOBQUI_SECRETS_KEY` and `JOOBQUI_PAYLOAD_KEYS`), or a volume at `/data` where the server keeps the ones it generates |

There is no licence, no enrollment token and nothing to register: the server is free, MIT-licensed software.

## 1. Start the server

```sh
docker run -d --name joobqui -p 127.0.0.1:4000:4000 -v joobqui-data:/data \
  -v "$PWD/secrets:/run/secrets:ro" \
  -e JOOBQUI_PUBLIC_URL=https://jobs.example.com \
  -e DATABASE_URL_FILE=/run/secrets/database_url \
  -e REDIS_URL_FILE=/run/secrets/redis_url \
  -e SESSION_SECRET_FILE=/run/secrets/session_secret \
  -e JOOBQUI_SETUP=off \
  ghcr.io/azutoolkit/joobqui-selfhosted:vX.Y.Z
```

The server applies the migrations and starts.

- `JOOBQUI_SETUP=off` only turns the setup page off: a server that is missing a connection then stops with one line
  saying what is missing, instead of waiting on a page nobody will open.
- Pass secrets as files or through your secret manager, not in a command line or a committed file.

## 2. Make the first admin and the SDK token

Nobody has signed in yet. Run the tasks of [First sign-in](./first-steps.md); both can be part of the same pipeline:

```sh
docker exec -e JOOBQUI_ACCOUNT_PASSWORD="$ADMIN_PASSWORD" joobqui ./joobqui accounts:create admin@example.com admin
```

The SDK token can be an environment variable from the start (`JOOBQUI_SDK_TOKEN_FILE`, at least 32 characters).

## Several instances

Every instance needs the same connections and the same secrets: give them the same environment, or mount the same
`/data` volume. See [Scale the server](../scale/index.md).

## Check it worked

```sh
docker exec joobqui ./joobqui doctor
```

prints one JSON line and exits with status 0 when PostgreSQL, Redis and the session secret are in order. If it does
not, see [The server will not start](/troubleshooting/server-start).
