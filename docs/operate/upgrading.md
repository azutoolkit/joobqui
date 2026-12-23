# Upgrading

## Versions that must match

| Rule | Why |
|---|---|
| Every SDK worker of a task queue whose blueprints use `heartbeat_ms` runs an SDK release that beats | An older worker ignores the task's `heartbeat_ms`, never beats, and its steps are timed out |
| An SDK talks to a server of its own version or later | An older server drops the blueprint fields it does not know |
| Upgrade every process before the first worker build promote or re-pin, and before a definition with scopes is registered | Older code cannot read `build_pinned` events or fold scope events |
| Redis 6.2 or newer | The SDK gateway and JoobQ need it |
| Stop every process before the first one on JoobQ 0.8 starts, and migrate the keyspace: see [Moving to JoobQ 0.8](#moving-to-joobq-08) | The keys moved to `joobq:v1:`: a 0.8 process does not read the old ones, and 0.7 and 0.8 processes must not share a Redis |
| Stop every worker and server older than this release before the first process on JoobQ 0.7 starts: see [Moving to JoobQ 0.7](#moving-to-joobq-07) | An old worker registers no heartbeat, so a new process treats the jobs it is running as a dead process's, puts them back on the queue, and they run twice |

## Supported versions

Only the **latest release** is supported, and it is the only one that receives fixes, security fixes included. We publish
fixes in new releases only: there are no patches for older ones, so apply updates in a reasonable time. The [Changelog](./changelog.md) lists every release; security fixes are announced with their release.

- Pin a release tag (`vX.Y.Z`) in production and move to the newest one when it ships.
- The server upgrades in place: its migrations run at start. Moving **back** to an older tag works only if that version
  can run on the newer schema, otherwise restore the backup (see [Roll back](#roll-back)).
- An SDK works with a server of its own version or later, so upgrade the server first.

## Image tags

| Tag | What it is |
|---|---|
| `ghcr.io/azutoolkit/joobqui-selfhosted:vX.Y.Z` | A release. Pin one of these in production |
| `ghcr.io/azutoolkit/joobqui-selfhosted:sha-<commit>` | One build, named by its commit: the first 12 characters, or the whole id |
| `ghcr.io/azutoolkit/joobqui-selfhosted:latest` (also `:master`) | The newest build. It changes without notice, so use it for a first look only |

Set the tag with `JOOBQUI_SELF_HOSTED_IMAGE` in `deploy/.env`. To upgrade, change the tag and follow the order below.

## Order

In short: the server first, then the workers. One release is an exception: the move to JoobQ 0.7 needs every old
process stopped first, see [Moving to JoobQ 0.7](#moving-to-joobq-07).

1. Back up PostgreSQL and the `/data` volume together: see [Backups and retention](./retention.md).
2. Run the new server's migrations (`./joobqui migrate`, or let the first instance apply them at start: the migrator holds a
   PostgreSQL advisory lock, so several instances starting at once do not race).
3. Replace the server instances one by one; on SIGTERM each one hands its leader leases over.
4. Upgrade the workers: an SDK talks to a server of its own version or later (an older server drops the blueprint
   fields it does not know), so they come after the server.

## Moving to JoobQ 0.9

From 0.9.0 the server runs on JoobQ 0.9.0, where JoobQ Pro is part of the open-source `joobq` shard and needs no key.
Nothing moves in Redis: the `joobq_pro:` keys are unchanged, so this move has no migration step.

- **Workflows, batches, rate limits, the unique-job release modes, latency percentiles and alerts are always
  available.** The server no longer answers `402 pro_required`. `GET /api/v1/capabilities` keeps `features.pro` (now
  always `true`) and `features.pro_lapsed` (now always `false`) for consoles and SDKs built earlier.
- **A Crystal application of your own** replaces the `joobq_pro` shard with `require "joobq/pro"`: see
  [SDKs: install and connect](../develop/README.md#crystal).

### Coming from a licensed server

From 0.9.0 the server needs no licence. It is MIT licensed, it never contacts the licence portal, and every feature is
on: single sign-on, audit streaming, any number of accounts and instances. Upgrading a server that was connected to
the portal needs no step of its own: replace the image as in [Order](#order). Your accounts, settings, jobs and the
`/data` volume stay as they are.

What is different after the upgrade:

- **No licence, no check-in.** The server makes no outbound call to JoobQ. You can close its outbound access to
  app.joobq.io.
- **No answer depends on a licence.** `402 paid_license_required`, `402 sso_upgrade_required`,
  `403 enterprise_required` and the account limit are gone. `GET /api/v1/capabilities` keeps `features.siem_streaming`,
  now always `true`.
- **Sign in with JoobQ is gone.** People who used it have no account on the server. If the server has no admin with
  a password yet, make one from the command line (`./joobqui accounts:create EMAIL USERNAME --role admin`). Then give
  the others an account, an invite or your own single sign-on: see [Accounts, SSO, 2FA, roles](./access.md).
- **The Licence card and the licence commands are gone.** **Settings** has no Licence category, and the binary has no
  `connect`, `disconnect`, `license:status` or `license:refresh`. `doctor` reports `database`, `redis` and `session`.
- **The public address is an ordinary setting.** Change it in **Settings → Connections** and restart.
- **These variables are no longer read.** The server warns once at start when one is set, and carries on. Remove them:
  `JOOBQUI_ENROLLMENT_TOKEN`, `JOOBQUI_ENROLLMENT_TOKEN_FILE`, `JOOBQUI_PORTAL_URL`, `JOOBQUI_DEPLOYMENT_NAME`,
  `JOOBQUI_LICENSE_DEV_BYPASS`, `JOOBQUI_LICENSE_PUBLIC_KEYS`, `JOOBQUI_LICENSE_PUBLIC_KEYS_FILE`,
  `JOOBQ_PRO_PUBLIC_KEYS`, `JOOBQ_PRO_LICENSE`, `JOOBQ_PRO_LICENSE_FILE`, and the older `JOOBQUI_LICENSE`,
  `JOOBQUI_LICENSE_FILE`, `JOOBQUI_LICENSE_PATH`, `JOOBQUI_SAAS_ISSUER`, `JOOBQUI_SAAS_ORGANIZATION_ID`,
  `JOOBQUI_SAAS_CLIENT_ID`, `JOOBQUI_SAAS_CLIENT_SECRET` and `JOOBQUI_SAAS_CLIENT_SECRET_FILE`.
- **The saved licence is ignored.** The settings file in `/data` keeps working: its licence fields are not read, and
  the next save leaves them out.

## Moving to JoobQ 0.8

This release runs on JoobQ 0.8.2 and JoobQ Pro 0.8.0, which keep every Redis key under `joobq:v1:` (a queue's waiting
jobs were under the bare queue name before). A 0.8 process does not read the old keys: until they are migrated the
console shows no waiting jobs, dead letters or counters, and the server and every `--worker` log an error at start that
names the task below. Like the 0.7 move, it needs every old process stopped; back up PostgreSQL and `/data` as in
[Order](#order) too.

1. Stop every process on the Redis: the server instances, every SDK worker, every `--worker` and every JoobQ Pro
   `Worker`. **Drain or wait out the SDK leases before you stop the server**: stop the SDK workers first and let them
   report what they hold to the old server, or wait until the leases pass their deadline (`ZCOUNT joobqui:sdk:leases NOW_MS +inf`
   answers `0`, with `NOW_MS` the current time in milliseconds), because only a running server settles a lease. The task sees only what Redis shows: a
   JoobQ worker with a heartbeat (`--worker`) and SDK task leases that have not expired (`joobqui:sdk:leases`). The
   server, the SDK workers and the Pro workers are not seen: stopping them is up to you. In Compose:
   `docker compose -f deploy/selfhosted.compose.yml --env-file deploy/.env stop app`, and for the services you started
   `docker compose -f deploy/selfhosted.compose.yml --env-file deploy/.env --profile worker --profile join-worker stop worker join-worker`.
2. Pull the new image, then look at what would move. A dry run moves and renames nothing:

   ```sh
   ./joobqui keyspace:migrate --dry-run
   ```

   In Compose, with the app services stopped (the task needs only PostgreSQL and Redis, which keep running), pull first so
   the image knows the task (an older one answers `Unknown task`):

   ```sh
   docker compose -f deploy/selfhosted.compose.yml --env-file deploy/.env pull app
   docker compose -f deploy/selfhosted.compose.yml --env-file deploy/.env run --rm app ./joobqui keyspace:migrate --dry-run
   ```

   It lists the `joobq:` keys it would rename, the queues the configuration names, and the lists it found that may be
   queues: every Redis list outside `joobq:*`, `joobqui:*` and `joobq_pro:*`, which includes your SDK queues and the
   engine's `wf_activities`, `wf_activities~<set>` and `wf_activities:<task queue>`. It also names JoobQ workers that are
   still running and SDK leases, open and expired apart.
3. Migrate. A list is moved as a queue only if the configuration names it, you name it with `--queue NAME` (repeat the
   flag), or you pass `--all-found`. A list nobody named is never renamed, because a Redis shared with another
   application may hold lists that are not queues. **After the dry run lists only your own queues**, take them all:

   ```sh
   ./joobqui keyspace:migrate --all-found
   ```

   On a Redis shared with another application, name your queues with `--queue` instead: `--all-found` would rename that
   application's lists too. With none of `--queue`, `--all-found` and `--leave-unnamed`, a run that finds lists nobody
   named **moves nothing and exits 1**, so a script cannot start a stack whose SDK queues are invisible; `--leave-unnamed`
   says you want them left where they are (it then moves the `joobq:` keys and the configured queues, warns, and exits 0).
   With `--queue` given, lists you did not name are left with a warning and the exit is 0.

   The task refuses (exit 1, nothing is written, the audit log included) while a JoobQ worker has a live heartbeat or an
   SDK lease has not expired. Expired leases are fine and are reported: the new server's reaper requeues them onto the v1
   list. When the SDK workers are gone and their leases will not expire soon, add `--ignore-leases`. If Redis fails half
   way the task says some keys may be partly moved and exits 1: run it again, it is idempotent. A finished move is
   recorded in the audit log as `keyspace.migrate` by `cli:<user>` (`cli:unknown` in a container that sets neither `USER` nor `LOGNAME`: add `-e USER=<you>` to `docker compose run`). Run it a second time: it prints `Nothing to migrate.`
4. Start the new server, then the new workers.

What does not move: the gateway's own keys (`joobqui:*`, including open SDK leases and their in-flight copies) and the
`joobq:unique:*` locks of SDK jobs. A job written by this release carries the stored format version `"v": 1`; one stored
before it has none and is read as before.

A lease that a gateway older than 0.7 claimed left its copy in JoobQ's shared processing list, and this release no longer
settles those. Move through 0.7 first, or wait until no SDK lease is open (`ZCARD joobqui:sdk:leases` answers `0`)
before you stop the old server.

To look for queue names yourself: `redis-cli --scan --type list | grep -vE '^(joobq|joobqui|joobq_pro):'`. If you embed
JoobQ in your own Crystal application instead of running this server, the move is JoobQ's
`JoobQ.migrate_keyspace!(queues: [...])`, described in JoobQ's "Upgrade the keyspace from 0.6".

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

Delivery is at least once in any case, so give a job with side effects a dedupe key ([Best practices](../best-practices.md)).

What else changes with it:

- JoobQ's coded errors end with ` [JQ-n] <url>`, for example
  `[JQ-401] https://azutoolkit.org/docs/joobqui/reference/error-codes#JQ-401`, in the logs and in the error text the
  console shows.
- Queues are first in, first out, and the console lists waiting and processing jobs from the head: the next to run is
  first.
- Redis 6.2 or newer is required (`BLMOVE`, `LMOVE`).
- A failed Crystal job waits a random time up to the exponential delay before its next attempt; SDK jobs keep the
  gateway's fixed delay ([Retries and the dead letter queue](../develop/jobs.md#retries-and-the-dead-letter-queue)).

## Runs in flight

- An SDK workflow run keeps the blueprint version it started with: a worker that registers a changed blueprint gets a new
  content hash, and only runs started after that use it.

## Check it worked

```sh
./joobqui doctor      # on every instance: database, Redis, session secret
```

Then look at the console's **Workers** page: every worker is back, at the version you expect.

## Roll back

Start the previous image tag again. The server never undoes a migration: if the older version cannot run on the newer
schema, restore the backup of step 1.
