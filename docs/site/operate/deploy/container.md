# A single container

Use this when PostgreSQL and Redis already exist: a managed service, or servers you run. The server is one container
with one volume.

## Start it

```sh
docker run -d --name joobqui --restart unless-stopped \
  -p 127.0.0.1:4000:4000 -v joobqui-data:/data \
  --read-only --tmpfs /tmp:size=16m,noexec,nosuid --cap-drop ALL --security-opt no-new-privileges \
  --init --stop-timeout 60 \
  ghcr.io/azutoolkit/joobqui-selfhosted:vX.Y.Z
docker logs joobqui     # the one-time setup code
```

Then finish [the setup page](./index.md#the-setup-page): it asks for the public address, the licence sign-in, Redis
and PostgreSQL. Put [a TLS proxy](./proxy.md) in front of port 4000 first.

The image runs as UID 10001, listens on port 4000 (`PORT`), sets `CRYSTAL_ENV=production` and checks its own health
with `GET /joobq/health/check`.

## Give it the connections yourself

Any setting the environment sets is not asked for on the setup page, cannot be changed in the console (it is shown as
**set by environment**), and wins over a saved value. This is how a deployment keeps a value in its own secret manager:

```sh
docker run -d --name joobqui --restart unless-stopped \
  -p 127.0.0.1:4000:4000 -v joobqui-data:/data \
  -v "$PWD/secrets:/run/secrets:ro" \
  -e DATABASE_URL_FILE=/run/secrets/database_url \
  -e REDIS_URL_FILE=/run/secrets/redis_url \
  -e JOOBQUI_PUBLIC_URL=https://jobs.example.com \
  ghcr.io/azutoolkit/joobqui-selfhosted:vX.Y.Z
```

`NAME_FILE` reads a value from a file, for `DATABASE_URL`, `REDIS_URL`, `SESSION_SECRET`, `JOOBQUI_SDK_TOKEN` and
`JOOBQUI_ENROLLMENT_TOKEN`. The files must be readable by UID 10001.

| Connection | Forms |
|---|---|
| PostgreSQL | `DATABASE_URL=postgres://user:password@host:5432/database` |
| Redis | `REDIS_URL=redis://[user:password@]host:6379[/db]`, `rediss://` for TLS, `unix:///path.sock`; or `REDIS_HOST`, `REDIS_PORT`, `REDIS_PASS` |

Over TLS the server checks Redis's certificate chain and that it was issued for the host you connect to (a DNS or IP address in the certificate); `REDIS_CA_FILE` adds a CA of your own to the system's. The
secrets the server would generate can be given too (`SESSION_SECRET`, `JOOBQUI_SECRETS_KEY`, `JOOBQUI_PAYLOAD_KEYS`):
then keep them, since they are no longer in `/data`. See [Secrets](../secrets.md).

## Without a container runtime

The image holds one static binary and its files in `/app`: `joobqui-selfhosted`, `public/` (the console) and
`config/`. Run it from that directory, as an unprivileged user, with `JOOBQUI_DATA_DIR` pointing at a directory only
that user can read. Stop it with SIGTERM and give it 25 seconds or more before a kill.

## Check it worked

```sh
docker exec joobqui ./joobqui doctor
curl -fsS https://jobs.example.com/joobq/health/check
```
