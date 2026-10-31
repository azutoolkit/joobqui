# CQL migrations

Both application entrypoints now use the pinned **CQL 1.0.2** migration framework:
versioned `CQL::Migration(V)` classes, `CQL::Migrator`, transactional DDL and the
native `cql_schema_migrations` ledger. There is no custom migration registration
API, runtime SQL-script splitter, or `JOOBQ_DB.build` schema bootstrap.

## Run migrations

Use the application's one-shot command so the correct migration profile and
existing-installation compatibility bridge are selected:

```sh
# SaaS, native development:
script/dev migrate
script/dev doctor

# SaaS, reference deployment:
docker compose run --rm --no-deps migrate
docker compose exec -T app joobqui doctor

# Licensed self-hosted deployment:
docker compose -f deploy/selfhosted.compose.yml run --rm migrate
```

For billing-enabled SaaS, retain the billing overlay on these commands. Run the
release migration before starting/replacing application replicas. Native SaaS
`script/dev` runs migrations before serving. The licensed self-hosted entrypoint
retains its startup migration behavior. Queue workers do not run migrations.

## Files and profiles

| Profile | Native CQL migration classes |
| --- | --- |
| SaaS control plane | `src/control_plane/migrations/<version>_<name>.cr`, namespace `JoobQUI::ControlPlane::Migrations` |
| Licensed self-hosted | `src/migrations/<version>_<name>.cr`, namespace `JoobQUI::Migrations` |

The wildcard require in each entrypoint discovers its files. CQL's global class
registry is never changed at runtime: a small adapter filters its public pending
query for the selected namespace. One binary can load both profiles in tests
without executing one profile's DDL in the other's database. Versions must be
unique across both profiles. The CQL ledger can contain both histories when an
existing database is intentionally shared/upgraded.

## Existing databases and rollback

The first run adopts known versions from the old `joobqui_migrations` table into
CQL's ledger. It does not replay applied DDL or data migrations. Account IDs,
password hashes, role decisions, environment IDs and sealed credentials stay
unchanged. Unknown versions are not imported into another profile.

The compatibility table remains as an **import source and mirror**, not a second
migration engine. New applications execute through CQL and mirror their successful
versions to it so a compatible older image does not rerun those changes during
application rollback. Existing history names/timestamps are retained in the original table. Native CQL
records use its normal name/version fields and nullable timestamp defaults. Do not
remove either ledger while older binaries or retained rollback images need them.
The pre-CQL SQL snapshots now live under `spec/fixtures/migrations/` solely for
upgrade verification; production images execute the native CQL classes.

All pending transactional migrations, history import and compatibility writes run
on one borrowed, already-budgeted PostgreSQL connection in one transaction. CQL
provides migration transactions, ordering, duplicate-version checks, its native
ledger and advisory lock. The adapter also takes the original shared PostgreSQL
advisory lock **before** creating tables, preserving coordination with old images
and bootstrap commands. No extra database pool is opened or owned by the adapter.
Run migrations outside a caller-owned transaction, at READ COMMITTED.

SaaS readiness now checks the complete required CQL profile, rather than treating
the final legacy history row as proof that the new runner has migrated. On the
first upgrade, migrate before serving; an old ledger alone is not readiness.

Schema dumping/automatic source synchronization is disabled in application runs,
so a read-only container filesystem is supported. Application migrations include
`ForwardOnly`; `down` deliberately raises. Roll back a compatible application
image against its expanded schema. Database restoration is a separate recovery
procedure, not an automatic down-migration.

## Add a migration

Use a new globally unique numeric version later than the profile's existing
versions, and place the class in the correct profile folder/namespace. The locked
official Azu CLI's migration generator produces `CQL::Migration` classes; if using
it as a scaffold, move/wrap the generated class into this application's profile
and review its SQL/DSL before running it. Do not run a generic migrator over the
unfiltered global registry or bypass the application compatibility bridge.

Example forward-only SaaS expansion, saved as
`src/control_plane/migrations/20261101000001_add_organization_label.cr`:

```crystal
module JoobQUI::ControlPlane::Migrations
  class AddOrganizationLabel < CQL::Migration(20261101000001)
    include JoobQUI::DatabaseMigrations::ForwardOnly

    def up
      schema.exec("ALTER TABLE organizations ADD COLUMN IF NOT EXISTS label TEXT")
    end
  end
end
```

This is an example, not a shipped schema change. Native CQL schema DSL is also
supported. Parameterize data values. Put each DDL command in its own statement;
do not split SQL on semicolons, especially for PostgreSQL function bodies. For
self-hosted account columns, update `src/config/database.cr` model metadata too.
Never edit a shipped version; add a subsequent expansion/data migration. Keep
changes compatible with the preceding application image. Nontransactional DDL
needs a separately reviewed operational procedure; the normal application batch
assumes transactional PostgreSQL DDL.

Do not fabricate applied history to skip a failing migration. Fix the failure or
use a tested restore procedure. Back up PostgreSQL and the matching encryption
key ring before a release migration.

## Validation

The PostgreSQL suite verifies native version registration and profile separation,
old-history adoption without replay, account/credential preservation, concurrent
fresh installs, repeated execution and transactional rollback of failed DDL and
both ledgers. Legacy tests cover self-hosted role-promotion preservation and the
original advisory-lock ordering.

```sh
CONTROL_TEST_DATABASE_URL=postgres://.../DISPOSABLE_DATABASE \
  python3 scripts/test-control-plane-tls.py
# Legacy regression tests use a separate fresh DATABASE_URL, Redis and session
# configuration as documented in the repository CI workflow.
```

Use disposable test databases. The release/restore runbooks remain in the
[deployment guide](deployment-guide.md).

Inspect the native ledger on the reference deployment:

```sh
docker compose exec -T postgres psql -U joobqui -d joobqui \
  -c 'SELECT version,name FROM cql_schema_migrations ORDER BY version'
```

Validated locally: **974 legacy regression examples**, **74 PostgreSQL/TLS
examples** (including concurrent fresh installs), and **18 focused migration
examples** passed. The production OCI image migrated and passed doctor with a
read-only filesystem. Upgrading the existing local application database preserved
all account IDs/password hashes and environment IDs/ciphertexts, with eight CQL
and compatibility records matching. Application rollback to the retained
pre-CQL image and forward deployment to the new image both passed readiness.
These are local validation results, not a claim that remote CI or publication ran.
