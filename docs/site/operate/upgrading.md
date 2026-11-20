# Upgrading

## Versions that must match

| Rule | Why |
|---|---|
| Every SDK worker of a task queue whose blueprints use `heartbeat_ms` runs an SDK release that beats | An older worker ignores the task's `heartbeat_ms`, never beats, and its steps are timed out |
| An SDK talks to a server of its own version or later | An older server drops the blueprint fields it does not know |
| Upgrade every process before the first worker build promote or re-pin, and before a definition with scopes is registered | Older code cannot read `build_pinned` events or fold scope events |
| Redis 6.2 or newer | The SDK gateway and JoobQ need it |
| Stop every worker and server older than this release before the first process on JoobQ 0.7 starts: see [Moving to JoobQ 0.7](#moving-to-joobq-0-7) | An old worker registers no heartbeat, so a new process treats the jobs it is running as a dead process's, puts them back on the queue, and they run twice |

## Supported versions

Only the **latest release** is supported, and it is the only one that receives fixes, security fixes included. We publish
fixes in new releases only: there are no patches for older ones, and Terms Section 3.4 asks you to apply updates in a
reasonable time. The [Changelog](./changelog.md) lists every release; security fixes are announced with their release.

- Pin a release tag (`vX.Y.Z`) in production and move to the newest one when it ships.
- The server upgrades in place: its migrations run at start. Moving **back** to an older tag works only if that version
  can run on the newer schema, otherwise restore the backup (see [Roll back](#roll-back)).
- An SDK works with a server of its own version or later, so upgrade the server first.

## Image tags

| Tag | What it is |
|---|---|
| `ghcr.io/azutoolkit/joobqui-selfhosted:vX.Y.Z` | A release. Pin one of these in production |
| `ghcr.io/azutoolkit/joobqui-selfhosted:sha-<12 characters>` | One build, named by its commit |
| `ghcr.io/azutoolkit/joobqui-selfhosted:latest` (also `:master`) | The newest build. It changes without notice, so use it for trials only |

Set the tag with `JOOBQUI_SELF_HOSTED_IMAGE` in `deploy/.env`. To upgrade, change the tag and follow the order below.

## Order

In short: the server first, then the workers. One release is an exception: the move to JoobQ 0.7 needs every old
process stopped first, see [Moving to JoobQ 0.7](#moving-to-joobq-0-7).

1. Back up PostgreSQL and the `/data` volume together: see [Backups and retention](./retention.md).
2. Run the new server's migrations (`./joobqui migrate`, or let the first instance apply them at start: the migrator holds a
   PostgreSQL advisory lock, so several instances starting at once do not race).
3. Replace the server instances one by one; on SIGTERM each one hands its leader leases over.
4. Upgrade the workers: an SDK talks to a server of its own version or later (an older server drops the blueprint
   fields it does not know), so they come after the server.

## Moving to JoobQ 0.7

This release runs on JoobQ 0.7.1 and JoobQ Pro 0.5. The server, every `--worker` process and every JoobQ Pro `Worker`
is a JoobQ process, and old and new ones must not run on the same Redis at the same time. It is the one upgrade where
the server does not simply come first: back up and migrate as in [Order](#order), and do these steps instead of
replacing the server instances one by one and upgrading the workers after them:

1. Stop the SDK workers and let them report what they hold to the **old** server, which keeps running. A lease settles
   only through a gateway call (complete, fail, ack) or the old gateway's sweeper, which takes back an expired lease.
2. Wait until no SDK lease is open: `ZCARD joobqui:sdk:leases` answers `0`.
3. Stop every old process: the old `--worker` processes, the JoobQ Pro `Worker`s and the old server instances.
4. Check that the lists the old processes held are empty. This prints only zeros:

   ```sh
   redis-cli --scan --pattern 'joobq:processing:*' | xargs -r -n1 redis-cli llen
   ```

   A new process recovers a list that is not empty as a dead process's jobs and puts them back on their queue; if an
   old worker is still running them, they run twice.
5. Start the new server, then the new workers.

Delivery is at least once in any case, so give a job with side effects a dedupe key ([Best practices](/best-practices)).

What else changes with it:

- JoobQ's coded errors end with ` [JQ-n] <url>`, for example `[JQ-401] https://joobq.io/errors/JQ-401`, in the logs
  and in the error text the console shows.
- Queues are first in, first out, and the console lists waiting and processing jobs from the head: the next to run is
  first.
- Redis 6.2 or newer is required (`BLMOVE`, `LMOVE`).
- A failed Crystal job waits a random time up to the exponential delay before its next attempt; SDK jobs keep the
  gateway's fixed delay ([Retries and the dead letter queue](/develop/jobs#retries-and-the-dead-letter-queue)).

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
