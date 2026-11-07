---
description: Upgrade a self-hosted server and its workers in the right order, and what happens to workflow runs in flight.
---

# Upgrade

*Self-hosted · Pro · JoobQUI*

## Versions that must match

| Rule | Why |
| --- | --- |
| Every process that conducts joobq-pro workflows on the same Redis runs **joobq-pro 0.4.1 or later** (this server pins `~> 0.4.1`) | An older engine ignores a blueprint's task queue and would send SDK steps to Crystal workers |
| Every SDK worker of a task queue whose blueprints use `heartbeat_ms` runs an SDK release that beats | An older worker ignores the task's `heartbeat_ms`, never beats, and its steps are timed out |
| An SDK talks to a server of its own version or later | An older server drops the blueprint fields it does not know |
| Upgrade every process before the first worker build promote or re-pin, and before a definition with scopes is registered | Older code cannot read `build_pinned` events or fold scope events |
| Redis 6.2 or newer | The gateway claims tasks with `LMOVE` |

## Order

1. Back up PostgreSQL (see [Back up and keep data](backups-and-retention.md)).
2. Upgrade the Crystal processes that conduct workflows (workers with joobq-pro) to joobq-pro 0.4.1 or later.
3. Upgrade the server instances one by one. Run the new server's migrations first (`./joobqui migrate`), or let the first
   instance apply them at start: the migrator holds a PostgreSQL advisory lock, so instances starting together do not
   race. On SIGTERM each old instance hands its leader leases over.
4. Upgrade the SDK workers, with the SDK of the new release from `sdks/<language>` (the SDKs are not on package
   registries). An SDK needs a server of its own version or later, so this comes after the server.

## Runs in flight

- An SDK workflow run keeps the blueprint version it started with: a worker that registers a changed blueprint gets a new
  content hash, and only runs started after that use it.
- Runs started before the engine conducted SDK workflows (earlier versions, or `JOOBQUI_WORKFLOW_ENGINE=false`) still
  arrive as one `kind: "workflow"` task that the SDK worker conducts itself.
