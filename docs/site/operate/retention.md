# Backups and retention

```mermaid
flowchart LR
  subgraph stores["What the server keeps, and where"]
    data[("/data volume<br/>licence · connections<br/>generated secrets and their key")]
    pg[("PostgreSQL<br/>accounts · tokens · audit<br/>channels · settings")]
    redis[("Redis<br/>queues · dead letters<br/>workflow histories")]
    archive[("Workflow archive<br/>optional directory")]
  end
  data --> b1["Copy the directory"]
  pg --> b2["pg_dump or snapshots"]
  redis --> b3["AOF or RDB files"]
  archive --> b4["Copy the directory"]
  b1 & b2 -. "restore these two together" .- note["Secrets in /data open<br/>what is sealed in PostgreSQL"]
```

<p class="diagram-caption">Four stores, four backups. The data volume and PostgreSQL belong together: one holds the
keys to what the other stores sealed.</p>

## Back up

Three stores, backed up together and from the same time if you can:

| Store | Holds | How |
|---|---|---|
| The `/data` volume | The licence, the connections, the generated secrets (`joobqui.conf`) and the file's key (`joobqui.key`) | Copy the directory. If you set `JOOBQUI_BOOTSTRAP_KEY` instead of keeping `joobqui.key`, keep a copy of the variable too: the file cannot be opened without it |
| PostgreSQL | Accounts, tokens, the audit trail, notification channels, saved settings | `pg_dump`, or your provider's snapshots, while the server runs |
| Redis | Queues, dead letters, workflow histories | Its own persistence files (AOF or RDB), or a managed Redis with persistence. The server does not configure it |

```sh
pg_dump --format=custom --file=joobqui-$(date +%F).dump "$DATABASE_URL"
```

With a workflow archive (`JOOBQUI_WORKFLOW_ARCHIVE_DIR`), back up its directory as well: it is the only copy of a run
once retention has deleted it from Redis.

## Restore

1. Stop every server instance.
2. Restore `/data` and PostgreSQL together, from the same backup:
   `pg_restore --clean --if-exists --dbname="$DATABASE_URL" joobqui-2026-10-23.dump`.
3. Restore Redis by stopping it, putting its files back and starting it.
4. Start the server. It applies any migration the dump is missing.

An old dump brings back accounts, roles and tokens as they were then: check who is an admin, and revoke again the
tokens that were revoked since. What to do when a store is lost and there is no backup of it is in
[Recovery](/troubleshooting/recovery).

## Retention

| Data | Setting | Default |
|---|---|---|
| Audit events | `JOOBQUI_AUDIT_RETENTION_DAYS` (whole days from 1) | 365 days; purged at start and then daily, recorded as `audit.purge` |
| Dead letters | `JOOBQUI_DLQ_RETENTION_DAYS` (1 to 36500; unset or 0 keeps them) | kept for ever |
| Finished workflows (Pro) | `JOOBQUI_WORKFLOW_RETENTION_DAYS` (1 to 36500; unset or 0 keeps them) | kept for ever. Deleted runs, their history and search indexes cannot be restored; open runs are never deleted |
| SDK batches (Pro) | none: a Redis expiry on the batch record | at least 30 days after the batch was created and after its last outcome; when a member is due later or lives longer, until its due time plus its lifetime plus 7 days. An outcome after that is not counted |
| Pacing | `JOOBQUI_RETENTION_BATCH` (1 to 5000), `JOOBQUI_RETENTION_INTERVAL_MINUTES` (1 to 1440) | 500, 60 |
| Sessions | `JOOBQUI_SESSION_TTL_MINUTES` (5 to 1440, from sign-in) | 60 |

Audit and dead-letter retention run without a Pro key; pruning workflows needs the engine. `GET /api/v1/workflow-retention`
shows whether finished workflows are pruned and what the last pass removed.

## The workflow archive <Badge type="warning" text="Pro" />

With `JOOBQUI_WORKFLOW_ARCHIVE_DIR` set, retention writes each finished run to a gzip JSON file there **before** deleting
it; a run that cannot be archived stays in Redis and is reported (`GET /api/v1/workflow-retention`,
`joobqui_workflow_archive_failures`). The start stops if the directory cannot be created or written.

- `JOOBQUI_WORKFLOW_ARCHIVE_MAX_RUNS` (default 50,000, at most 200,000) drops the oldest files beyond it;
  `JOOBQUI_WORKFLOW_ARCHIVE_MAX_BYTES` (default 16 MiB, 64 KiB to 64 MiB) is the largest run archived.
- `JOOBQUI_WORKFLOW_ARCHIVE_REDACT` (default `true`) masks secret-looking keys and error texts and keeps no payloads in the
  stored state. A redacted archive **cannot be replayed** (`409 archive_redacted`). It is masking, not the removal of
  personal data.
- The archive is per instance: any instance can win the retention lease, so for a complete archive run retention on one
  instance or mount shared storage. Once an instance has run a pass with an archive, an instance without one skips the
  pass rather than delete runs unarchived.

The console reads it through `GET /api/v1/workflow-archive` and `GET /api/v1/workflow-archive/:id`, and
`POST /api/v1/workflow-archive/:id/replay` replays an unredacted run against the definition registered now.

## Erasure

`./joobqui accounts:erase EMAIL --yes` (or `POST /api/v1/users/:id/erase`, admin) deactivates the account, ends its sessions,
revokes its tokens and replaces its email and username with `erased-<id>@invalid`; audit rows naming the old email are
rewritten. It cannot be undone and is refused for the last active admin. Backups still hold the old data: erase again after
a restore.
