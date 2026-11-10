# Upgrading

## Versions that must match

| Rule | Why |
|---|---|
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

Set the tag with `JOOBQUI_SELF_HOSTED_IMAGE` in `deploy/.env`. To upgrade, change the tag and follow the order below.

## Order

In short: the server first, then the workers.

1. Back up PostgreSQL and the `/data` volume together: see [Backups and retention](./retention.md).
2. Run the new server's migrations (`./joobqui migrate`, or let the first instance apply them at start: the migrator holds a
   PostgreSQL advisory lock, so several instances starting at once do not race).
3. Replace the server instances one by one; on SIGTERM each one hands its leader leases over.
4. Upgrade the workers: an SDK talks to a server of its own version or later (an older server drops the blueprint
   fields it does not know), so they come after the server.

## Runs in flight

- An SDK workflow run keeps the blueprint version it started with: a worker that registers a changed blueprint gets a new
  content hash, and only runs started after that use it.

## Check it worked

```sh
./joobqui doctor      # on every instance: database, Redis, session secret, licence
```

Then look at the console's **Workers** page: every worker is back, at the version you expect.

## Roll back

Start the previous image tag again. The server never undoes a migration: if the older version cannot run on the newer
schema, restore the backup of step 1.
