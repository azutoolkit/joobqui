# Upgrading

## Versions that must match

| Rule | Why |
|---|---|
| Every process that conducts joobq-pro workflows on the same Redis runs **joobq-pro 0.4.1 or later** (this server pins `~> 0.4.1`) | An older engine ignores a blueprint's task queue and would send SDK steps to Crystal workers |
| Every SDK worker of a task queue whose blueprints use `heartbeat_ms` runs an SDK release that beats | An older worker ignores the task's `heartbeat_ms`, never beats, and its steps are timed out |
| An SDK talks to a server of its own version or later | An older server drops the blueprint fields it does not know |
| Upgrade every process before the first worker build promote or re-pin, and before a definition with scopes is registered | Older code cannot read `build_pinned` events or fold scope events |
| Redis 6.2 or newer | The SDK gateway and JoobQ need it |

## Image tags

| Tag | What it is |
|---|---|
| `ghcr.io/azutoolkit/joobqui-selfhosted:vX.Y.Z` | A release. Pin one of these in production |
| `ghcr.io/azutoolkit/joobqui-selfhosted:sha-<12 characters>` | One build, named by its commit |
| `ghcr.io/azutoolkit/joobqui-selfhosted:latest` (also `:master`) | The newest build. It changes without notice, so use it for trials only |

Set the tag with `JOOBQUI_SELF_HOSTED_IMAGE` in `deploy/.env`, and use the same image for the server and its
`--worker` processes. To upgrade, change the tag and follow the order below.

## Order

In short: Crystal workers, then the server, then the SDK workers.

1. Back up PostgreSQL and the `/data` volume together (see [Backups](#backups) and [Backups and retention](./retention.md)).
2. Upgrade the workers that conduct workflows (Crystal workers with joobq-pro).
3. Run the new server's migrations (`./joobqui migrate`, or let the first instance apply them at start: the migrator holds a
   PostgreSQL advisory lock, so several instances starting at once do not race).
4. Replace the server instances one by one; on SIGTERM each one hands its leader leases over.
5. Upgrade the SDK workers: an SDK talks to a server of its own version or later (an older server drops the blueprint
   fields it does not know), so they come after the server.

## Runs in flight

- An SDK workflow run keeps the blueprint version it started with: a worker that registers a changed blueprint gets a new
  content hash, and only runs started after that use it.

## Backups

Back up the server's `/data` volume with PostgreSQL, at the same time. It holds `joobqui.conf`, the settings file the
setup page and the Settings page write, encrypted: the connections, the public address, the licence, the server's own
key that signs its check-ins, and the secrets the server generated for itself (`SESSION_SECRET`,
`JOOBQUI_SECRETS_KEY`, `JOOBQUI_PAYLOAD_KEYS`). Its key is `joobqui.key` beside it, or `JOOBQUI_BOOTSTRAP_KEY` if you
set that: then keep a copy of the variable too, since the file cannot be opened without it. Restore the volume and the
database together, with the server stopped.

The generated secrets are not rotated by the console, and the settings file is not meant to be edited. To manage one
yourself, set its variable in the environment of every process: it wins over the saved value from then on (see
[Configuration](/reference/configuration)). Changing `SESSION_SECRET` signs everybody out; changing
`JOOBQUI_SECRETS_KEY` makes the secrets sealed with the old key unreadable; payload keys are rotated by putting the new
key first and keeping the old one after it until no job sealed with it is left.

Lost the volume, or its key? See [Troubleshooting](/troubleshooting/#the-server-stops-cannot-be-opened-with-this-key-or-its-key-is-missing).

## Moving to the Compose file with the setup page

Earlier Compose files passed `DATABASE_URL`, `REDIS_URL`, `SESSION_SECRET` and `JOOBQUI_SDK_TOKEN` as Docker secrets and
ran a `migrate` service. The current `selfhosted.compose.yml` passes none of them: the setup page asks for the
connections and the server migrates at start. For a deployment that already runs, either keep your earlier file, or
move to the new one and keep the secrets it already has: set `SESSION_SECRET` (and `JOOBQUI_SECRETS_KEY` and
`JOOBQUI_PAYLOAD_KEYS` if you set them) on the `app` service as before. The setup page generates only the secrets the
environment does not set; new ones would sign everybody out and leave the secrets sealed with the old keys unreadable.
Enter the same PostgreSQL and Redis on the setup page (or keep their variables too), and save the SDK token on the
**Settings → Security** page.
